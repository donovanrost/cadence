defmodule Cadence.Commanding.CommandGroupViews.Waiting do
  @moduledoc """
  Command groups waiting on an uplink (#58): which source endpoints a group targets, and which
  groups still have queued members on given endpoints. The console uses these to say which
  pass a group waits for, and whether a blocked pass holds any group back.
  """

  import Ecto.Query

  alias Cadence.Commanding.CommandGroups.Contracts.CommandGroup
  alias Cadence.Commanding.Queue.CommandRequestRow
  alias Cadence.Commanding.Queue.Groups.CommandGroupRow
  alias Cadence.Platform.Repo

  @doc """
  `%{group_id => [source_endpoint_ref]}` in target order. `targets: :first` reads only each
  group's first target (its lowest index), so the rows are the endpoints of one target whatever
  the group's size.
  """
  @spec endpoints(binary(), binary(), [binary()], keyword()) :: %{binary() => [binary()]}
  def endpoints(org, mission, group_ids, opts \\ [])
  def endpoints(_org, _mission, [], _opts), do: %{}

  def endpoints(org, mission, group_ids, opts) do
    from(r in CommandRequestRow,
      where:
        r.organization_id == ^org and r.mission_id == ^mission and
          r.command_group_id in ^group_ids,
      distinct: true,
      order_by: [asc: r.command_group_id, asc: r.group_target_index, asc: r.source_endpoint_ref],
      select: {r.command_group_id, r.group_target_index, r.source_endpoint_ref}
    )
    |> first_target(Keyword.get(opts, :targets, :all))
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 2))
    |> Map.new(fn {group_id, refs} -> {group_id, Enum.uniq(refs)} end)
  end

  defp first_target(query, :all), do: query

  defp first_target(query, :first) do
    where(
      query,
      [r],
      r.group_target_index ==
        fragment(
          "(SELECT min(m.group_target_index) FROM commanding.command_requests m WHERE m.command_group_id = ?)",
          r.command_group_id
        )
    )
  end

  @doc "Ids of groups with members still queued on any of `source_endpoint_refs`."
  @spec queued_on(binary(), binary(), [binary()]) :: [binary()]
  def queued_on(_org, _mission, []), do: []

  def queued_on(org, mission, source_endpoint_refs) do
    from(r in CommandRequestRow,
      where:
        r.organization_id == ^org and r.mission_id == ^mission and
          not is_nil(r.command_group_id) and r.lifecycle_state == "queued" and
          r.source_endpoint_ref in ^source_endpoint_refs,
      distinct: true,
      order_by: r.command_group_id,
      select: r.command_group_id
    )
    |> Repo.all()
  end

  @doc """
  Groups with members still queued on any of `source_endpoint_refs`, as a page: `{first_ids,
  total}`, the first `limit` ids in id order and how many there are. One statement; the count is a
  window over the same rows, so the cost is the page, not the groups.
  """
  @spec queued_page(binary(), binary(), [binary()], pos_integer()) ::
          {[binary()], non_neg_integer()}
  def queued_page(_org, _mission, [], _limit), do: {[], 0}

  def queued_page(org, mission, source_endpoint_refs, limit) do
    groups =
      from(r in CommandRequestRow,
        where:
          r.organization_id == ^org and r.mission_id == ^mission and
            not is_nil(r.command_group_id) and r.lifecycle_state == "queued" and
            r.source_endpoint_ref in ^source_endpoint_refs,
        group_by: r.command_group_id,
        select: %{id: r.command_group_id}
      )

    rows =
      from(g in subquery(groups),
        order_by: g.id,
        limit: ^limit,
        select: {g.id, over(count())}
      )
      |> Repo.all()

    {Enum.map(rows, &elem(&1, 0)), rows |> List.first({nil, 0}) |> elem(1)}
  end

  @doc """
  The queued groups that still have a member queued, newest request first, at most `limit:` of
  them: `{groups, more?}`. One statement over the groups with an `EXISTS` on their queued
  requests; no member is read for its stage (R80, QA-5501).
  """
  @spec queued_groups(binary(), binary(), keyword()) :: {[CommandGroup.t()], boolean()}
  def queued_groups(org, mission, opts) do
    limit = Keyword.fetch!(opts, :limit)

    rows =
      from(g in CommandGroupRow,
        as: :group,
        where:
          g.organization_id == ^org and g.mission_id == ^mission and g.state == "queued" and
            exists(
              from(r in CommandRequestRow,
                where:
                  r.organization_id == ^org and r.mission_id == ^mission and
                    r.command_group_id == parent_as(:group).command_group_id and
                    r.lifecycle_state == "queued",
                select: 1
              )
            ),
        order_by: [desc: g.requested_at, desc: g.command_group_id],
        limit: ^(limit + 1)
      )
      |> Repo.all()

    {rows |> Enum.take(limit) |> Enum.map(&CommandGroupRow.to_domain/1), length(rows) > limit}
  end

  @doc """
  Armed groups (`queued`, with members still queued) of each spacecraft, oldest GO first (the order
  a named release sends them in): `%{spacecraft_id => {first_group_ids, total}}`, `first_group_ids`
  at most `limit` long. `endpoints` is `[{source_endpoint_ref, spacecraft_id}]`.

  One statement: the groups are ranked and counted per spacecraft in SQL (a group armed on two
  endpoints of one spacecraft counts once), so what is read is the page, never every armed group.
  Ties on the GO time sort bytewise on the id (#56: no collation-dependent order).
  """
  @spec armed_on(binary(), binary(), [{binary(), binary()}], pos_integer()) ::
          %{binary() => {[binary()], non_neg_integer()}}
  def armed_on(_org, _mission, [], _limit), do: %{}

  def armed_on(org, mission, endpoints, limit) do
    {refs, owners} = Enum.unzip(endpoints)

    armed =
      from(
        m in fragment(
          "SELECT * FROM unnest(?::text[], ?::text[]) AS m(ref, spacecraft_id)",
          ^refs,
          ^owners
        ),
        join: r in CommandRequestRow,
        on: r.source_endpoint_ref == fragment("?", m.ref),
        join: g in CommandGroupRow,
        on:
          g.organization_id == r.organization_id and g.mission_id == r.mission_id and
            g.command_group_id == r.command_group_id,
        where:
          r.organization_id == ^org and r.mission_id == ^mission and g.state == "queued" and
            r.lifecycle_state == "queued",
        group_by: [
          fragment("?", m.spacecraft_id),
          r.command_group_id,
          g.decided_at,
          g.resolved_at,
          g.requested_at
        ],
        select: %{
          spacecraft_id: fragment("?", m.spacecraft_id),
          group_id: r.command_group_id,
          at: fragment("coalesce(?, ?, ?)", g.decided_at, g.resolved_at, g.requested_at)
        }
      )

    ranked =
      from(a in subquery(armed),
        windows: [
          per_craft: [
            partition_by: a.spacecraft_id,
            order_by: [asc_nulls_first: a.at, asc: fragment("? COLLATE \"C\"", a.group_id)]
          ]
        ],
        select: %{
          spacecraft_id: a.spacecraft_id,
          group_id: a.group_id,
          rank: over(row_number(), :per_craft),
          total: over(count(), partition_by: a.spacecraft_id)
        }
      )

    from(t in subquery(ranked),
      where: t.rank <= ^limit,
      order_by: [asc: t.spacecraft_id, asc: t.rank],
      select: {t.spacecraft_id, t.group_id, t.total}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0))
    |> Map.new(fn {craft, rows} ->
      {craft, {Enum.map(rows, &elem(&1, 1)), rows |> hd() |> elem(2)}}
    end)
  end
end

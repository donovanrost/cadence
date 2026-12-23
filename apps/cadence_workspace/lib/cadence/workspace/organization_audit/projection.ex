defmodule Cadence.Workspace.OrganizationAudit.Projection do
  @moduledoc """
  The organization audit's Workspace-owned table (`workspace.organization_audit_entries`).

  The table holds every entry of every registered source (`Contracts.Source`), never a capped
  window. `refresh/1` is the build: the first one for an organization reads everything (the
  backfill, run by the refresher), a later one asks each source only for entries since the
  organization's watermark less an overlap (`:organization_audit_overlap_ms`, 60 s, for late
  commits and clock skew) and upserts them by their stable entry key, so an entry read twice is one
  row. Entries each keep their place in the merge (`mission_pos`, `source_pos`, `seq`), so events at
  one instant read in the order the merge always gave them. `page/2` is the screen's one statement:
  window, actor, kinds and mission filters, order and paging all happen in SQL.

  A read never builds (R88, DEC-R88-1): `OrganizationAudit.list/2` reads `page/2` and `built_at/1`,
  and when the entries are older than `config :cadence_workspace, :organization_audit_ttl_ms`
  (`stale?/1`) asks `OrganizationAudit.Refresher` for a build, which runs outside the request.
  What an incremental refresh does not do, and a full `rebuild/1` does: drop an entry
  whose source row was deleted, re-word an old sentence that bakes in a name (a spacecraft, a
  mission's name inside an approval-setting line) after the name changed, and fold a command
  group's cancels that arrived after the first build into the one entry per group and reason. Fact
  driven refresh, one writer at a time, is the follow-up that removes the bound.
  """

  import Ecto.Query

  alias Cadence.Platform.Repo
  alias Cadence.Platform.ScopedReadUpdates
  alias Cadence.Workspace.OrganizationAudit.{BuildRow, EntryRow, Sources}

  @default_ttl_ms 5_000
  @default_overlap_ms 60_000
  @chunk 1_000
  @keys ~w(kind id name label)a
  @fields ~w(id at actor kind action target mission reason)a

  @doc "When the organization's entries were last built (`nil`: never built)."
  @spec built_at(binary()) :: DateTime.t() | nil
  def built_at(organization_id) do
    Repo.one(
      from(b in BuildRow, where: b.organization_id == ^organization_id, select: b.built_at)
    )
  end

  @doc "Whether entries built at `built_at` are past the bound (never built is past it)."
  @spec stale?(DateTime.t() | nil) :: boolean()
  def stale?(nil), do: true

  def stale?(built_at),
    do: DateTime.diff(DateTime.utc_now(), built_at, :millisecond) >= ttl_ms()

  @doc "Builds the organization's entries: everything the first time, then what is new."
  @spec refresh(binary()) :: :ok
  def refresh(organization_id) do
    case built_at(organization_id) do
      nil ->
        rebuild(organization_id)

      built_at ->
        write(organization_id, DateTime.add(built_at, -overlap_ms(), :millisecond), false)
    end
  end

  @doc "Replaces the organization's entries with everything its sources hold now."
  @spec rebuild(binary()) :: :ok
  def rebuild(organization_id), do: write(organization_id, nil, true)

  defp write(organization_id, since, replace?) do
    built_at = DateTime.utc_now()
    rows = organization_id |> Sources.collect(since) |> Enum.map(&row(organization_id, &1))

    {:ok, :ok} =
      Repo.transaction(fn ->
        Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", [
          "organization_audit:" <> organization_id
        ])

        if replace?,
          do: Repo.delete_all(from(e in EntryRow, where: e.organization_id == ^organization_id))

        rows
        |> Enum.chunk_every(@chunk)
        |> Enum.each(
          &Repo.insert_all(EntryRow, &1,
            on_conflict: {:replace_all_except, [:organization_id, :entry_key]},
            conflict_target: [:organization_id, :entry_key]
          )
        )

        Repo.insert_all(BuildRow, [%{organization_id: organization_id, built_at: built_at}],
          on_conflict: [set: [built_at: built_at]],
          conflict_target: :organization_id
        )

        :ok
      end)

    # An open console audit screen refetches (realtime.md, resource `audit`).
    ScopedReadUpdates.publish(:audit_built, organization_id, nil)
  end

  @doc """
  One page, newest first (`{events, more?}`), as unnamed events. A mission-scoped event carries
  `mission_live?: true`: its mission's name is the organization's current one, read by the caller.
  """
  @spec page(binary(), map()) :: {[map()], boolean()}
  def page(organization_id, opts) do
    rows =
      from(e in EntryRow,
        where: e.organization_id == ^organization_id,
        order_by: [desc: e.at, asc: e.mission_pos, asc: e.source_pos, asc: e.seq],
        offset: ^opts.offset,
        limit: ^(opts.limit + 1)
      )
      |> filter(opts)
      |> Repo.all()

    {page, rest} = Enum.split(rows, opts.limit)
    {Enum.map(page, &event/1), rest != []}
  end

  defp filter(query, opts) do
    query
    |> where_mission(opts[:mission_id])
    |> where_from(opts[:from])
    |> where_to(opts[:to])
    |> where_actor(opts[:actor_id])
    |> where_kinds(opts[:kinds])
  end

  defp where_mission(query, nil), do: query

  defp where_mission(query, id),
    do: where(query, [e], is_nil(e.scope_mission_id) or e.scope_mission_id == ^id)

  defp where_from(query, nil), do: query
  defp where_from(query, from), do: where(query, [e], e.at >= ^from)

  defp where_to(query, nil), do: query
  defp where_to(query, to), do: where(query, [e], e.at < ^to)

  defp where_actor(query, nil), do: query

  defp where_actor(query, actor_id),
    do: where(query, [e], fragment("?->>'id'", e.actor) == ^actor_id)

  defp where_kinds(query, kinds) when kinds in [nil, []], do: query
  defp where_kinds(query, kinds), do: where(query, [e], e.kind in ^kinds)

  defp row(organization_id, %{event: event} = entry) do
    %{
      organization_id: organization_id,
      entry_key: entry.key,
      entry_id: event.id,
      at: event.at,
      kind: event.kind,
      action: event.action,
      reason: event.reason,
      actor: json(event.actor),
      target: json(event.target),
      mission: json(event.mission),
      extra: extra(event),
      scope_mission_id: entry.scope_mission_id,
      mission_pos: entry.mission_pos,
      source_pos: entry.source_pos,
      seq: entry.seq
    }
  end

  defp event(row) do
    %{
      id: row.entry_id,
      at: row.at,
      actor: atomize(row.actor),
      kind: row.kind,
      action: row.action,
      target: atomize(row.target),
      mission: atomize(row.mission),
      reason: row.reason,
      mission_live?: row.scope_mission_id != nil
    }
    |> Map.merge(unextra(row.extra))
  end

  # What an event carries beyond the common fields (a platform event's organization, an approval
  # setting's raw before and after) is kept as it was, so the page is the one the merge made.
  defp extra(event) do
    case Map.drop(event, @fields) do
      empty when map_size(empty) == 0 -> nil
      extra -> :erlang.term_to_binary(extra)
    end
  end

  defp unextra(nil), do: %{}
  defp unextra(binary), do: :erlang.binary_to_term(binary)

  defp json(nil), do: nil
  defp json(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp atomize(nil), do: nil
  defp atomize(map), do: Map.new(map, fn {key, value} -> {atom(key), value} end)

  defp atom(key),
    do: Enum.find(@keys, &(Atom.to_string(&1) == key)) || String.to_existing_atom(key)

  defp ttl_ms,
    do: Application.get_env(:cadence_workspace, :organization_audit_ttl_ms, @default_ttl_ms)

  defp overlap_ms,
    do:
      Application.get_env(:cadence_workspace, :organization_audit_overlap_ms, @default_overlap_ms)
end

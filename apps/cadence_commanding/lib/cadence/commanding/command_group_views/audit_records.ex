defmodule Cadence.Commanding.CommandGroupViews.AuditRecords do
  @moduledoc """
  The commanding records the organization audit reads (director 11-15, ux U59). Nothing is
  written here: every entry comes from a record commanding already keeps. Every read covers a
  list of missions in one statement, and each record carries its `mission_id`.

    * `group_events`: a group's decisions from `command_group_events` (submitted, GO, GO with
      exclusions, NO-GO, sent back, aborted, released on a contact, HOLD acknowledged, a
      member canceled by an operator), each with its group's summary fields.
    * `group_cancels`: Cadence's own cancels of group members (expiry, fail-closed, a catalog
      change), folded to one row per group and reason, from each request's
      `metadata["cancellation"]`.

  Every command request belongs to a group (`command_requests.command_group_id` is NOT NULL), so
  a request has no audit entry of its own: its approvals and cancels are its group's events.

  Each query is bounded by the window (`from`/`to`) and holds every row in it: a group of thousands
  of members still gives a handful of rows (folded per group and reason), never one per member.
  """

  import Ecto.Query

  alias Cadence.Commanding.Queue.CommandRequestRow
  alias Cadence.Commanding.Queue.Groups.{CommandGroupEventRow, CommandGroupRow}
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo

  @group_kinds ~w(submitted approved approved_with_exclusions sent_back rejected aborted
                  released_on_contact hold_acknowledged member_canceled)

  @type window :: %{optional(:from) => DateTime.t() | nil, optional(:to) => DateTime.t() | nil}

  @spec records(binary(), [binary()], window()) :: map()
  def records(_org, [], _window),
    do: %{group_events: [], group_cancels: []}

  def records(org, missions, window) do
    %{
      group_events: group_events(org, missions, window),
      group_cancels: group_cancels(org, missions, window)
    }
  end

  @doc "The requests with one of `request_ids` in one of `missions`, keyed by `{mission_id, request_id}`."
  @spec requests_by_id(binary(), [binary()], [binary()]) :: %{{binary(), binary()} => struct()}
  def requests_by_id(_org, _missions, []), do: %{}

  def requests_by_id(org, missions, request_ids) do
    CommandRequestRow
    |> where(
      [r],
      r.organization_id == ^org and r.mission_id in ^missions and
        r.command_request_id in ^request_ids
    )
    |> Repo.all()
    |> Map.new(&{{&1.mission_id, &1.command_request_id}, CommandRequestRow.to_domain(&1)})
  end

  @doc "A group's summary: id, title, command names in order, target count, own_values, sent_back_from."
  @spec groups(binary(), [binary()]) :: %{binary() => map()}
  def groups(_org, []), do: %{}

  def groups(org, ids) do
    CommandGroupRow
    |> where([g], g.organization_id == ^org and g.command_group_id in ^ids)
    |> select([g], %{
      id: g.command_group_id,
      title: g.title,
      commands: g.commands_document,
      targets: g.targets_document,
      sent_back_from: g.sent_back_from
    })
    |> Repo.all()
    |> Map.new(&{&1.id, summary(&1)})
  end

  @doc "When each group was sent back (its latest `sent_back` event), for the resent line."
  @spec sent_back_at([binary()]) :: %{binary() => DateTime.t()}
  def sent_back_at([]), do: %{}

  def sent_back_at(ids) do
    CommandGroupEventRow
    |> where([e], e.command_group_id in ^ids and e.kind == "sent_back")
    |> group_by([e], e.command_group_id)
    |> select([e], {e.command_group_id, max(e.at)})
    |> Repo.all()
    |> Map.new()
  end

  defp group_events(org, missions, window) do
    CommandGroupEventRow
    |> join(:inner, [e], g in CommandGroupRow, on: g.command_group_id == e.command_group_id)
    |> where(
      [e, g],
      e.mission_id in ^missions and g.organization_id == ^org and e.kind in ^@group_kinds
    )
    |> in_window(:at, window)
    |> order_by([e], desc: e.at, desc: e.event_id)
    |> select([e], {e.command_group_id, e})
    |> Repo.all()
    |> Enum.map(fn {id, row} ->
      row
      |> CommandGroupEventRow.to_domain()
      |> Map.merge(%{command_group_id: id, mission_id: row.mission_id})
    end)
    |> then(fn events ->
      groups = groups(org, events |> Enum.map(& &1.command_group_id) |> Enum.uniq())
      Enum.map(events, &Map.put(&1, :group, Map.get(groups, &1.command_group_id)))
    end)
  end

  defp group_cancels(org, missions, window) do
    CommandRequestRow
    |> where(
      [r],
      r.organization_id == ^org and r.mission_id in ^missions and
        not is_nil(r.command_group_id) and r.lifecycle_state == "canceled" and
        fragment(
          "?->'value'->'cancellation'->'actor'->>'actor_kind' = 'system'",
          r.metadata_document
        )
    )
    |> canceled_in_window(window)
    |> group_by([r], [
      r.mission_id,
      r.command_group_id,
      fragment("?->'value'->'cancellation'->>'reason'", r.metadata_document)
    ])
    |> order_by([r], asc: r.mission_id, asc: r.command_group_id)
    |> select([r], %{
      mission_id: r.mission_id,
      command_group_id: r.command_group_id,
      reason: fragment("?->'value'->'cancellation'->>'reason'", r.metadata_document),
      actor_id: min(fragment("?->'value'->'cancellation'->'actor'->>'id'", r.metadata_document)),
      count: count(r.command_request_id),
      at: max(fragment("(?->'value'->'cancellation'->>'at')::timestamptz", r.metadata_document)),
      endpoints: fragment("array_agg(DISTINCT ?)", r.source_endpoint_ref)
    })
    |> Repo.all()
    |> then(fn rows ->
      groups = groups(org, rows |> Enum.map(& &1.command_group_id) |> Enum.uniq())
      Enum.map(rows, &Map.put(&1, :group, Map.get(groups, &1.command_group_id)))
    end)
  end

  defp in_window(query, field, window) do
    query
    |> then(fn q ->
      case window[:from] do
        %DateTime{} = from -> where(q, [r], field(r, ^field) >= ^from)
        _none -> q
      end
    end)
    |> then(fn q ->
      case window[:to] do
        %DateTime{} = to -> where(q, [r], field(r, ^field) < ^to)
        _none -> q
      end
    end)
  end

  defp canceled_in_window(query, window) do
    query
    |> where([r], not is_nil(fragment("?->'value'->'cancellation'->>'at'", r.metadata_document)))
    |> then(fn q ->
      case window[:from] do
        %DateTime{} = from ->
          where(
            q,
            [r],
            fragment("(?->'value'->'cancellation'->>'at')::timestamptz", r.metadata_document) >=
              ^from
          )

        _none ->
          q
      end
    end)
    |> then(fn q ->
      case window[:to] do
        %DateTime{} = to ->
          where(
            q,
            [r],
            fragment("(?->'value'->'cancellation'->>'at')::timestamptz", r.metadata_document) <
              ^to
          )

        _none ->
          q
      end
    end)
  end

  defp summary(row) do
    commands =
      row.commands
      |> JsonDocument.unwrap_value()
      |> List.wrap()
      |> Enum.sort_by(&(&1["position"] || 0))

    %{
      id: row.id,
      title: row.title,
      commands: Enum.map(commands, &(&1["name"] || &1["command_id"])),
      target_count: row.targets |> JsonDocument.unwrap_value() |> List.wrap() |> length(),
      # Targets with values of their own on any command (Compose "Per target").
      own_values:
        commands |> Enum.flat_map(&Map.keys(&1["per_target"] || %{})) |> Enum.uniq() |> length(),
      sent_back_from: row.sent_back_from
    }
  end
end

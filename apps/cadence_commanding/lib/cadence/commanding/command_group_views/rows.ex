defmodule Cadence.Commanding.CommandGroupViews.Rows do
  @moduledoc """
  The command group rows only the group screens read (Z1-S7): the group list, the members of
  several groups at once, a group's timeline events and what the GO recorded about withdrawn
  model approvals for many requests. Keyed reads that control's workflows share
  (`fetch`, `members`, `fetch_by_operation`, `pending_entry_ids`) stay in
  `Cadence.Commanding.Queue.Groups.GroupStore` and reach Reads through `Cadence.Commanding.Queue`.
  """

  import Ecto.Query

  alias Cadence.Commanding.CommandGroups.Contracts.CommandGroup
  alias Cadence.Commanding.Queue.CommandApprovalRow
  alias Cadence.Commanding.Queue.CommandRequestRow
  alias Cadence.Commanding.Queue.Groups.{CommandGroupEventRow, CommandGroupRow}
  alias Cadence.Commanding.Requests.Contracts.CommandRequest
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo

  @spec list(binary(), binary(), keyword()) :: [CommandGroup.t()]
  def list(org, mission, opts \\ []) do
    scoped(org, mission)
    |> filter_states(Keyword.get(opts, :states))
    |> order_by([g], desc: g.requested_at, desc: g.command_group_id)
    |> limit(^Keyword.get(opts, :limit, 100))
    |> Repo.all()
    |> Enum.map(&CommandGroupRow.to_domain/1)
  end

  @doc """
  `withdrawn_seen/3` for many requests in one query: `%{request_id => basis | nil}`; a request
  with no GO row, or one that predates the record, is absent (read it as `:unrecorded`).
  """
  @spec withdrawn_seen_for(binary(), binary(), [binary()]) :: %{binary() => binary() | nil}
  def withdrawn_seen_for(_org, _mission, []), do: %{}

  def withdrawn_seen_for(org, mission, request_ids) do
    CommandApprovalRow
    |> where(
      [a],
      a.organization_id == ^org and a.mission_id == ^mission and
        a.command_request_id in ^request_ids and a.decision in ["approved", "not_required"]
    )
    |> order_by([a], asc: a.decided_at)
    |> select([a], {a.command_request_id, a.metadata_document})
    |> Repo.all()
    |> Enum.reduce(%{}, fn {request_id, document}, acc ->
      case document |> JsonDocument.unwrap_value() |> Map.fetch("withdrawn_seen") do
        {:ok, seen} -> Map.put(acc, request_id, seen)
        :error -> Map.delete(acc, request_id)
      end
    end)
  end

  @doc "Members of several groups at once, `%{command_group_id => [request]}`."
  @spec members_of(binary(), binary(), [binary()]) :: %{binary() => [CommandRequest.t()]}
  def members_of(_org, _mission, []), do: %{}

  def members_of(org, mission, ids) do
    CommandRequestRow
    |> where(
      [r],
      r.organization_id == ^org and r.mission_id == ^mission and r.command_group_id in ^ids
    )
    |> order_by([r], asc: r.group_target_index, asc: r.group_position)
    |> Repo.all()
    |> Enum.group_by(& &1.command_group_id, &CommandRequestRow.to_domain/1)
  end

  @spec events(binary(), binary()) :: [map()]
  def events(mission, id) do
    CommandGroupEventRow
    |> where([e], e.mission_id == ^mission and e.command_group_id == ^id)
    |> order_by([e], asc: e.at, asc: e.event_id)
    |> Repo.all()
    |> Enum.map(&CommandGroupEventRow.to_domain/1)
  end

  defp scoped(org, mission),
    do: where(CommandGroupRow, [g], g.organization_id == ^org and g.mission_id == ^mission)

  defp filter_states(query, nil), do: query

  defp filter_states(query, states),
    do: where(query, [g], g.state in ^Enum.map(states, &to_string/1))
end

defmodule Cadence.Commanding.Queue.RequestStore do
  @moduledoc """
  Reads of command requests and approval decisions. A request is written only as a command
  group's member (`Groups.GroupStore`).
  """

  import Ecto.Query

  alias Cadence.Commanding.Queue.{CommandApprovalRow, CommandRequestRow}
  alias Cadence.Commanding.Requests.Contracts.{CommandApproval, CommandRequest}

  alias Cadence.Platform.Repo

  @spec fetch_request(binary(), binary(), binary()) ::
          {:ok, CommandRequest.t()} | {:error, term()}
  def fetch_request(organization_id, mission_id, command_request_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(command_request_id) do
    with {:ok, %CommandRequestRow{} = row} <-
           fetch_request_row(organization_id, mission_id, command_request_id) do
      {:ok, CommandRequestRow.to_domain(row)}
    end
  end

  @spec list_requests(binary(), binary(), keyword()) :: [CommandRequest.t()]
  def list_requests(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    CommandRequestRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> maybe_filter_equals(:source_endpoint_ref, Keyword.get(opts, :source_endpoint_ref))
    |> maybe_filter_equals(:lifecycle_state, normalized_filter(opts, :lifecycle_state))
    |> maybe_filter_in(:source_endpoint_ref, Keyword.get(opts, :source_endpoint_refs))
    |> maybe_filter_in(:command_request_id, Keyword.get(opts, :command_request_ids))
    |> order_by([row], asc: row.requested_at, asc: row.command_request_id)
    |> Repo.all()
    |> Enum.map(&CommandRequestRow.to_domain/1)
  end

  @doc """
  The newest `per_pair` requests of each (source endpoint, command) pair named, in one query (a
  window over the pair, newest first): `%{{source_endpoint_ref, command_id} => [request]}`. Asking
  for the cross product of `refs` and `command_ids` reads pairs nobody asked for; the caller keeps
  the ones it wants.
  """
  @spec newest_by_pair(binary(), binary(), [binary()], [binary()], pos_integer()) ::
          %{{binary(), binary()} => [CommandRequest.t()]}
  def newest_by_pair(_org, _mission, [], _command_ids, _per_pair), do: %{}
  def newest_by_pair(_org, _mission, _refs, [], _per_pair), do: %{}

  def newest_by_pair(organization_id, mission_id, refs, command_ids, per_pair) do
    ranked =
      from(row in CommandRequestRow,
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.source_endpoint_ref in ^refs and row.command_id in ^command_ids,
        select: %{
          id: row.command_request_id,
          rank:
            over(fragment("row_number()"),
              partition_by: [row.source_endpoint_ref, row.command_id],
              order_by: [desc: row.requested_at, desc: row.command_request_id]
            )
        }
      )

    from(row in CommandRequestRow,
      join: ranked in subquery(ranked),
      on: ranked.id == row.command_request_id,
      where:
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          ranked.rank <= ^per_pair,
      order_by: [desc: row.requested_at, desc: row.command_request_id]
    )
    |> Repo.all()
    |> Enum.map(&CommandRequestRow.to_domain/1)
    |> Enum.group_by(&{&1.source_endpoint_ref, &1.command_id})
  end

  @spec fetch_approval(binary(), binary(), binary()) ::
          {:ok, CommandApproval.t()} | {:error, term()}
  def fetch_approval(organization_id, mission_id, command_approval_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(command_approval_id) do
    case Repo.get_by(CommandApprovalRow,
           organization_id: organization_id,
           mission_id: mission_id,
           command_approval_id: command_approval_id
         ) do
      nil -> {:error, :command_approval_not_found}
      # #117 step 4b (api-ops on #639): a release's not_required record isn't an approval a
      # read shows; it's the four-eyes record's, and the audit's with #239.
      %CommandApprovalRow{decision: "not_required"} -> {:error, :command_approval_not_found}
      %CommandApprovalRow{} = row -> {:ok, CommandApprovalRow.to_domain(row)}
    end
  end

  @spec list_approvals(binary(), binary(), keyword()) :: [CommandApproval.t()]
  def list_approvals(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    CommandApprovalRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.decision != "not_required"
    )
    |> maybe_filter_equals(:command_request_id, Keyword.get(opts, :command_request_id))
    |> maybe_filter_equals(:decision, normalized_filter(opts, :decision))
    |> order_by([row], asc: row.decided_at, asc: row.command_approval_id)
    |> Repo.all()
    |> Enum.map(&CommandApprovalRow.to_domain/1)
  end

  @doc false
  @spec fetch_request_row(binary(), binary(), binary()) :: {:ok, struct()} | {:error, term()}
  def fetch_request_row(organization_id, mission_id, command_request_id) do
    case Repo.get_by(CommandRequestRow,
           organization_id: organization_id,
           mission_id: mission_id,
           command_request_id: command_request_id
         ) do
      nil -> {:error, :command_request_not_found}
      %CommandRequestRow{} = row -> {:ok, row}
    end
  end

  defp normalized_filter(opts, key) do
    case Keyword.get(opts, key) do
      nil -> nil
      value when is_atom(value) -> Atom.to_string(value)
      value when is_binary(value) -> value
    end
  end

  # `field IN (...)` for a list filter (one parameter, whatever its length); nil is no filter.
  defp maybe_filter_in(query, _field, nil), do: query

  defp maybe_filter_in(query, field, values) when is_list(values) do
    values = Enum.map(values, &if(is_atom(&1), do: Atom.to_string(&1), else: &1))
    where(query, [row], field(row, ^field) in ^values)
  end

  defp maybe_filter_equals(query, _field, nil), do: query

  defp maybe_filter_equals(query, field, value) when is_atom(value) do
    where(query, [row], field(row, ^field) == ^Atom.to_string(value))
  end

  defp maybe_filter_equals(query, field, value) when is_binary(value) do
    where(query, [row], field(row, ^field) == ^value)
  end
end

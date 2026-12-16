defmodule Cadence.Reads.ActivationApplyAttention do
  @moduledoc """
  The `activation_apply` source of the mission attention read (director, 2026-11-13): an approved
  activation whose apply failed (`apply_failed`) or stalled midway (`apply_stalled`: in progress
  past `Resume.stalled_after_ms/0` with no executor holding its lock), so someone retries it
  (`Control.Activations.resume/4`, the console's `Retry apply`).

  Nothing to acknowledge. An item is open until its execution succeeds (resolved, action
  `applied`) or a newer activation of the mission succeeds (action `superseded`);
  `resolved_by` kind `system`. One item per request, id = the activation request id. The words
  and the stuck rule are control's (`Cadence.Control.ActivationExecution`); the console's
  activation rows use the same ones.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  import Ecto.Query

  alias Cadence.Attention.Issues
  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Control.ActivationExecution, as: ControlActivations
  alias Cadence.Control.ActivationExecution.ExecutionRow
  alias Cadence.Management.Activations, as: ManagementActivations
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo
  alias Cadence.Reads.MissionRuntimeStatus

  @source "activation_apply"
  # The item's own keys on the wire `attention` object (Retry apply, ux U41).
  @wire_keys [
    :error_code,
    :error,
    :retryable,
    :activation_request_id,
    :summary,
    :kind,
    :spacecraft_ids,
    :spacecraft_count,
    :runtime_not_applied,
    :since,
    :approved_by,
    :approved_at
  ]
  @resolved_window_s 60

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  @impl true
  def wire_keys, do: @wire_keys

  @impl true
  def issues(%Query{} = query),
    do: Issues.build(__MODULE__, items(query.organization_id, query.mission_id), query)

  # P1 while an apply that would bring the runtime up is stuck (ux U41).
  def rank(item, _now) do
    p1? = Map.get(item, :runtime_not_applied) == true
    if p1?, do: {1, :critical, nil}, else: {2, :caution, nil}
  end

  # One row for one cause: the apply failure carries the runtime's not-applied state.
  def supersedes(_item), do: ["mission_runtime"]

  @spec items(binary(), binary()) :: [map()]
  def items(org, mission) do
    now = DateTime.utc_now()
    executions = executions(org, mission)

    executions
    |> Enum.filter(&stuck?(&1, now))
    |> Enum.reject(&superseded_at(&1, executions))
    |> Enum.sort_by(&since/1, DateTime)
    |> Enum.map(&item/1)
    |> flag_runtime(org, mission)
  end

  # While an apply is stuck, its item says whether the runtime is also not applied (it hides the
  # runtime's own item); one row for one cause.
  defp flag_runtime([], _org, _mission), do: []

  defp flag_runtime(items, org, mission) do
    not_applied? = match?(%{state: "not_applied"}, MissionRuntimeStatus.status(org, mission))
    Enum.map(items, &Map.put(&1, :runtime_not_applied, not_applied?))
  end

  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  @impl true
  def resolved_since(org, mission, %DateTime{} = since) do
    executions = executions(org, mission)

    for row <- executions,
        {action, at} <- List.wrap(resolution(row, executions)),
        DateTime.compare(at, since) != :lt,
        DateTime.diff(DateTime.utc_now(), at) <= @resolved_window_s do
      %{
        id: row.activation_request_id,
        source: @source,
        resolved_by: %{"kind" => "system"},
        action: action,
        resolved_at: at
      }
    end
  end

  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: 0}
  @impl true
  def counts(org, mission), do: %{open: length(items(org, mission)), acknowledged: 0}

  defp executions(org, mission) do
    ExecutionRow
    |> where([e], e.organization_id == ^org and e.mission_id == ^mission)
    |> order_by([e], asc: e.started_at)
    |> Repo.all()
  end

  defp stuck?(row, now), do: ControlActivations.stuck_execution?(row, now)

  # A newer activation of the mission applied after this one started: this one is moot.
  defp superseded_at(row, executions) do
    executions
    |> Enum.find(fn other ->
      other.status == :succeeded and other.activation_request_id != row.activation_request_id and
        DateTime.after?(other.started_at, row.started_at)
    end)
    |> case do
      nil -> nil
      newer -> newer.completed_at
    end
  end

  # Only executions that were stuck and got out of it resolve; a first-time success doesn't.
  defp resolution(%{status: :succeeded} = row, _executions) do
    if restarted?(row), do: {"applied", row.completed_at}
  end

  defp resolution(row, executions) do
    case superseded_at(row, executions) do
      %DateTime{} = at -> {"superseded", at}
      nil -> nil
    end
  end

  # A resumed execution names its resumer as the executor (Control.Activations.resume/4).
  defp restarted?(row),
    do: match?(%{"kind" => "user"}, unwrap(row.executor_actor_document))

  defp since(row), do: ControlActivations.execution_since(row)

  defp item(row) do
    error = unwrap(row.error_document) || %{}
    code = if row.status == :failed, do: error["code"]
    description = describe(row.activation_request_id)
    ids = description.spacecraft_ids

    %{
      id: row.activation_request_id,
      source: @source,
      conflict: if(row.status == :failed, do: "apply_failed", else: "apply_stalled"),
      state: "open",
      error_code: code,
      error: error_sentence(row.status, code, row, ids),
      # Retry apply can succeed; otherwise the next step is a new request (ux U41).
      retryable: row.status == :in_progress or ControlActivations.retryable_error_code?(code),
      activation_request_id: row.activation_request_id,
      summary: description.summary,
      kind: description.kind,
      spacecraft_ids: ids,
      spacecraft_id: if(match?([_one], ids), do: hd(ids)),
      spacecraft_count: length(ids),
      since: since(row),
      raised_at: since(row)
    }
    |> Map.merge(approval(row))
  end

  # U41's meta line, "Approved by Mira K. at 02:10Z" (fe-ops). A request approved by policy alone
  # has no human decision: both null.
  defp approval(row) do
    case ManagementActivations.latest_decisions(row.organization_id, row.mission_id, [
           row.activation_request_id
         ]) do
      %{} = decisions when map_size(decisions) == 1 ->
        [decision] = Map.values(decisions)
        name = decision.actor["display_name"] || decision.actor["name"]
        %{approved_by: %{id: decision.actor_id, name: name}, approved_at: decision.decided_at}

      _none ->
        %{approved_by: nil, approved_at: nil}
    end
  end

  defp describe(request_id), do: ControlActivations.describe_activation(request_id)

  defp error_sentence(status, code, row, ids),
    do: ControlActivations.execution_error_sentence(status, code, row, ids)

  defp unwrap(document), do: JsonDocument.unwrap_value(document)
end

defmodule Cadence.Control.Execution.RuntimeAttentionActions do
  @moduledoc """
  The operator actions behind the attention sources about a pass's live data and jobs, owned by the
  Contacts area (ux U47, U49, U54): acknowledging dropped frames (`ingress_backpressure`),
  retrying or discarding quarantined archive entries (`archive_quarantine`) and retrying or closing
  a job whose outcome is unknown (`job_outcome_unknown`).

  An `Cadence.Platform.Attention.Contracts.Actor`. Each action writes through the owning feature
  (`Cadence.MissionRuntime.Ingress`, `Cadence.MissionRuntime.Protocol`, `Cadence.Platform.Jobs`), publishes
  `:attention_changed` and answers with what the source needs to word its item. Retry or discard is
  the answer for quarantined entries and jobs, so acknowledging those is
  `{:error, :attention_item_not_open}`. Only operators acknowledge lost telemetry
  (`{:forbidden, :lost}` without a signed-in user).
  """

  @behaviour Cadence.Platform.Attention.Contracts.Actor

  alias Cadence.MissionRuntime.Ingress
  alias Cadence.MissionRuntime.Protocol
  alias Cadence.Platform.Attention.Contracts.Issue
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Jobs
  alias Cadence.Platform.ScopedReadUpdates

  @impl true
  def sources, do: ~w(ingress_backpressure archive_quarantine job_outcome_unknown)

  @impl true
  # Only dropped frames (lost telemetry) are acknowledged; a filling buffer clears itself.
  def act(:acknowledge, "ingress_backpressure", scope, mission, key, _input, _before) do
    with {:ok, "frames_dropped", contact, binding} <- parse_id(key),
         {:ok, actor} <- actor(scope, {:forbidden, :lost}) do
      Ingress.acknowledge_dropped_frames(mission, {mission, contact, binding}, actor)
    else
      {:ok, _other_conflict, _contact, _binding} -> {:error, :attention_item_not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  # Retry or discard is the answer for these (ux U49, U54).
  def act(:acknowledge, source, _scope, _mission, _key, _input, _before)
      when source in ["archive_quarantine", "job_outcome_unknown"],
      do: {:error, :attention_item_not_open}

  # Synchronous: the entries are re-indexed now; the source words what still fails.
  def act(:retry, "archive_quarantine", scope, mission, _key, _input, %Issue{} = before) do
    with {:ok, actor} <- actor(scope, :forbidden),
         {:ok, {contact_id, code}} <- quarantine_key(before),
         {:ok, %{indexed: indexed, still_failing: still}} <-
           Protocol.retry_quarantine_item(mission, contact_id, code, actor) do
      publish(scope, mission)

      {:ok,
       %{actor: actor, indexed: indexed, still_failing: still, contact_id: contact_id, code: code}}
    end
  end

  # Discard: the entries leave the quarantine, unarchived. The reason is required.
  def act(
        :resolve,
        "archive_quarantine",
        scope,
        mission,
        _key,
        %{reason: text},
        %Issue{} = before
      ) do
    note = String.trim(text || "")

    with {:ok, actor} <- actor(scope, :forbidden),
         :ok <- if(note == "", do: {:error, :reason_required}, else: :ok),
         {:ok, {contact_id, code}} <- quarantine_key(before),
         {:ok, _discarded} <-
           Protocol.discard_quarantine_item(mission, contact_id, code, actor, note) do
      publish(scope, mission)
      {:ok, %{actor: actor, note: note}}
    end
  end

  def act(action, "archive_quarantine", _scope, _mission, _key, _input, nil)
      when action in [:retry, :resolve],
      do: {:error, :attention_item_not_found}

  # Close without retry: the job stays as it is. The note is required (for the audit).
  def act(:resolve, "job_outcome_unknown", scope, mission, key, %{reason: text}, _before) do
    note = String.trim(text || "")

    with {:ok, actor} <- actor(scope, :forbidden),
         :ok <- if(note == "", do: {:error, :reason_required}, else: :ok) do
      decide_job(scope, mission, key, :closed, actor, note)
    end
  end

  # The job goes back in the queue, the only way it runs again. The caller has the operator's
  # confirmation; the note is optional.
  def act(:retry, "job_outcome_unknown", scope, mission, key, input, _before) do
    note = input |> Map.get(:note) |> optional_note()

    with {:ok, actor} <- actor(scope, :forbidden) do
      decide_job(scope, mission, key, :retried, actor, note)
    end
  end

  def act(_action, _source, _scope, _mission, _key, _input, _before),
    do: {:error, :attention_item_not_found}

  defp decide_job(scope, mission, id, decision, actor, note) do
    with {:ok, job} <- Jobs.fetch_outcome_unknown_job(mission, id),
         {:ok, row} <- Jobs.decide_outcome_unknown(job, decision, actor, note) do
      publish(scope, mission)
      {:ok, %{job: job, row: row}}
    end
  end

  defp optional_note(note) when is_binary(note) do
    if String.trim(note) != "", do: String.trim(note)
  end

  defp optional_note(_none), do: nil

  # The item id's parts: `<conflict>:<realized_contact_id>:<provider_binding_id>`.
  defp parse_id(id) do
    case String.split(id, ":", parts: 3) do
      [conflict, contact, binding] when contact != "" and binding != "" ->
        {:ok, conflict, contact, binding}

      _other ->
        {:error, :attention_item_not_found}
    end
  end

  defp quarantine_key(%Issue{key: key}) do
    case Protocol.parse_quarantine_item_id(key) do
      {:ok, parsed} -> {:ok, parsed}
      :error -> {:error, :attention_item_not_found}
    end
  end

  defp publish(%Scope{} = scope, mission),
    do: ScopedReadUpdates.publish(:attention_changed, scope.organization_id, mission)

  # todo(authz): Cedar should decide who may act on these items (any mission operator today).
  defp actor(%Scope{user: %{user_id: id, display_name: name}}, _refusal),
    do: {:ok, %{"kind" => "user", "id" => id, "name" => name}}

  defp actor(%Scope{}, refusal), do: {:error, refusal}
end

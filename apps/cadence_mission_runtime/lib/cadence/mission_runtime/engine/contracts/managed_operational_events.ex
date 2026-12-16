defmodule Cadence.MissionRuntime.Engine.Contracts.ManagedOperationalEvents do
  @moduledoc """
  Operational events of the runtime's managed capabilities (the operational event vocabulary of this
  feature): the `managed_*` capability records, action requests and timer events, built from the
  `Runtime.Managed*` records. Replay re-persists these records with a replay run id, which scopes the
  event id and marks the actor as the replay.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  import Cadence.Platform.OperationalEvents.Contracts.Fields

  alias Cadence.MissionRuntime.Engine.Contracts.{
    ManagedActionRequest,
    ManagedCapabilityRecord,
    ManagedTimerEvent
  }

  alias Cadence.Platform.OperationalEvents.Contracts.Event

  @impl true
  def kinds do
    Enum.map(
      [
        :managed_action_requested,
        :managed_capability_initialized,
        :managed_capability_record_handled,
        :managed_capability_timer_handled,
        :managed_timer_canceled,
        :managed_timer_fired,
        :managed_timer_scheduled
      ],
      &%{kind: &1, retention: :runtime}
    )
  end

  @impl true
  def subject_kinds, do: [:capability_instance]

  @impl true
  def source_record_kinds,
    do: [:managed_action_request, :managed_capability_record, :managed_timer_event]

  def from_managed_capability_record(
        %ManagedCapabilityRecord{} = capability_record,
        replay_run_id \\ nil
      ) do
    scope = maybe_put_replay_run_id(managed_capability_scope(capability_record), replay_run_id)

    payload =
      maybe_put_replay_run_id(managed_capability_payload(capability_record), replay_run_id)

    Event.new(%{
      event_id:
        scoped_event_id(
          "managed_capability_record",
          capability_record.capability_record_id,
          replay_run_id
        ),
      mission_id: capability_record.mission_id,
      occurred_at: capability_record.recorded_at,
      recorded_at: capability_record.recorded_at,
      effective_at: capability_record.recorded_at,
      category: :runtime,
      kind: managed_capability_record_kind(capability_record.event_kind),
      severity: :info,
      actor: replay_actor(replay_run_id),
      subject: %{kind: :capability_instance, id: capability_record.capability_instance_id},
      scope: scope,
      causality:
        maybe_put_replay_run_id(
          %{
            correlation_id: capability_record.capability_instance_id,
            source_record_kind: :managed_capability_record,
            source_record_id: capability_record.capability_record_id
          },
          replay_run_id
        ),
      payload: payload,
      current: payload,
      metadata: maybe_put_replay_run_id(capability_record.metadata, replay_run_id)
    })
  end

  def from_managed_action_request(
        %ManagedActionRequest{} = action_request,
        replay_run_id \\ nil
      ) do
    scope = maybe_put_replay_run_id(managed_action_scope(action_request), replay_run_id)
    payload = maybe_put_replay_run_id(managed_action_payload(action_request), replay_run_id)

    Event.new(%{
      event_id:
        scoped_event_id("managed_action_request", action_request.action_request_id, replay_run_id),
      mission_id: action_request.mission_id,
      occurred_at: action_request.requested_at,
      recorded_at: action_request.requested_at,
      effective_at: action_request.requested_at,
      category: :runtime,
      kind: :managed_action_requested,
      severity: :info,
      actor: replay_actor(replay_run_id),
      subject: %{kind: :capability_instance, id: action_request.capability_instance_id},
      scope: scope,
      causality:
        maybe_put_replay_run_id(
          %{
            correlation_id: action_request.capability_instance_id,
            source_record_kind: :managed_action_request,
            source_record_id: action_request.action_request_id
          },
          replay_run_id
        ),
      payload: payload,
      current: payload,
      metadata: action_request.request_document
    })
  end

  def from_managed_timer_event(%ManagedTimerEvent{} = timer_event, replay_run_id \\ nil) do
    scope = maybe_put_replay_run_id(managed_timer_scope(timer_event), replay_run_id)
    payload = maybe_put_replay_run_id(managed_timer_payload(timer_event), replay_run_id)

    Event.new(%{
      event_id: scoped_event_id("managed_timer_event", timer_event.timer_event_id, replay_run_id),
      mission_id: timer_event.mission_id,
      occurred_at: timer_event.occurred_at,
      recorded_at: timer_event.occurred_at,
      effective_at: timer_event.occurred_at,
      category: :runtime,
      kind: managed_timer_event_kind(timer_event.event_kind),
      severity: :info,
      actor: replay_actor(replay_run_id),
      subject: %{kind: :capability_instance, id: timer_event.capability_instance_id},
      scope: scope,
      causality:
        maybe_put_replay_run_id(
          %{
            correlation_id: "#{timer_event.capability_instance_id}:#{timer_event.timer_key}",
            source_record_kind: :managed_timer_event,
            source_record_id: timer_event.timer_event_id
          },
          replay_run_id
        ),
      payload: payload,
      current: payload,
      metadata: maybe_put_replay_run_id(timer_event.metadata, replay_run_id)
    })
  end

  defp managed_capability_record_kind(:initialized), do: :managed_capability_initialized
  defp managed_capability_record_kind(:record_handled), do: :managed_capability_record_handled
  defp managed_capability_record_kind(:timer_handled), do: :managed_capability_timer_handled

  defp managed_capability_scope(%ManagedCapabilityRecord{} = capability_record) do
    %{
      capability_instance_id: capability_record.capability_instance_id,
      binding_set_id: capability_record.binding_set_id,
      activation_id: capability_record.activation_id,
      partition_affinity: capability_record.partition_affinity,
      partition_value: capability_record.partition_value,
      packet_id: capability_record.packet_id,
      evidence_id: capability_record.evidence_id,
      timer_key: capability_record.timer_key
    }
    |> compact()
  end

  defp managed_capability_payload(%ManagedCapabilityRecord{} = capability_record) do
    Map.merge(managed_capability_scope(capability_record), %{
      capability_record_id: capability_record.capability_record_id,
      family_key: capability_record.family_key,
      binding_set_version: capability_record.binding_set_version,
      event_kind: capability_record.event_kind,
      emitted_record_kinds: capability_record.emitted_record_kinds,
      emitted_record_count: capability_record.emitted_record_count,
      action_request_count: capability_record.action_request_count,
      state_snapshot: capability_record.state_snapshot,
      recorded_at: capability_record.recorded_at,
      record_metadata: capability_record.metadata
    })
  end

  defp managed_action_scope(%ManagedActionRequest{} = action_request) do
    %{
      capability_instance_id: action_request.capability_instance_id,
      binding_set_id: action_request.binding_set_id,
      activation_id: action_request.activation_id,
      partition_affinity: action_request.partition_affinity,
      partition_value: action_request.partition_value,
      packet_id: action_request.packet_id,
      evidence_id: action_request.evidence_id
    }
    |> compact()
  end

  defp managed_action_payload(%ManagedActionRequest{} = action_request) do
    Map.merge(managed_action_scope(action_request), %{
      action_request_id: action_request.action_request_id,
      family_key: action_request.family_key,
      binding_set_version: action_request.binding_set_version,
      action_kind: action_request.action_kind,
      request_document: action_request.request_document,
      requested_at: action_request.requested_at
    })
  end

  defp managed_timer_event_kind(:scheduled), do: :managed_timer_scheduled
  defp managed_timer_event_kind(:fired), do: :managed_timer_fired
  defp managed_timer_event_kind(:canceled), do: :managed_timer_canceled

  defp managed_timer_scope(%ManagedTimerEvent{} = timer_event) do
    %{
      capability_instance_id: timer_event.capability_instance_id,
      binding_set_id: timer_event.binding_set_id,
      activation_id: timer_event.activation_id,
      partition_affinity: timer_event.partition_affinity,
      partition_value: timer_event.partition_value,
      packet_id: timer_event.packet_id,
      evidence_id: timer_event.evidence_id,
      timer_key: timer_event.timer_key
    }
    |> compact()
  end

  defp managed_timer_payload(%ManagedTimerEvent{} = timer_event) do
    Map.merge(managed_timer_scope(timer_event), %{
      timer_event_id: timer_event.timer_event_id,
      family_key: timer_event.family_key,
      binding_set_version: timer_event.binding_set_version,
      event_kind: timer_event.event_kind,
      due_at: timer_event.due_at,
      occurred_at: timer_event.occurred_at,
      timer_metadata: timer_event.metadata
    })
  end
end

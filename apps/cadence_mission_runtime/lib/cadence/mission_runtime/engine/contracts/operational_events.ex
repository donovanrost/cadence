defmodule Cadence.MissionRuntime.Engine.Contracts.OperationalEvents do
  @moduledoc """
  Operational events of the runtime's transports (the operational event vocabulary of this feature):
  the `transport_*` capability records, action requests and timer events, built from the
  `Runtime.Transport*` records. The replay run id, when given, scopes the event id and marks the actor
  as the replay. Payload keys are the record's fields; the transport-execution interval projection in
  Reads reads them.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  import Cadence.Platform.OperationalEvents.Contracts.Fields

  alias Cadence.Platform.OperationalEvents.Contracts.Event

  alias Cadence.MissionRuntime.Engine.Contracts.{
    TransportActionRequest,
    TransportCapabilityRecord,
    TransportTimerEvent
  }

  @impl true
  def kinds do
    Enum.map(
      [
        :transport_action_requested,
        :transport_control_input_handled,
        :transport_event_handled,
        :transport_initialized,
        :transport_timer_canceled,
        :transport_timer_fired,
        :transport_timer_handled,
        :transport_timer_scheduled
      ],
      &%{kind: &1, retention: :runtime}
    )
  end

  @impl true
  def retention_classes, do: [%{name: :runtime, floor_window?: true}]

  @impl true
  def subject_kinds, do: [:transport, :capability_instance]

  @impl true
  def source_record_kinds,
    do: [:transport_capability_record, :transport_action_request, :transport_timer_event]

  def from_transport_capability_record(
        %TransportCapabilityRecord{} = capability_record,
        replay_run_id \\ nil
      ) do
    scope = maybe_put_replay_run_id(transport_capability_scope(capability_record), replay_run_id)

    payload =
      maybe_put_replay_run_id(transport_capability_payload(capability_record), replay_run_id)

    Event.new(%{
      event_id:
        scoped_event_id(
          :transport_capability_record,
          capability_record.transport_record_id,
          replay_run_id
        ),
      mission_id: capability_record.mission_id,
      occurred_at: capability_record.recorded_at,
      recorded_at: capability_record.recorded_at,
      effective_at: capability_record.recorded_at,
      category: :comms,
      kind: transport_capability_record_kind(capability_record.event_kind),
      severity: :info,
      actor: replay_actor(replay_run_id),
      subject: %{kind: :transport, id: capability_record.capability_instance_id},
      scope: scope,
      causality:
        maybe_put_replay_run_id(
          %{
            correlation_id: capability_record.capability_instance_id,
            source_record_kind: :transport_capability_record,
            source_record_id: capability_record.transport_record_id
          },
          replay_run_id
        ),
      payload: payload,
      current: payload,
      metadata: maybe_put_replay_run_id(capability_record.metadata, replay_run_id)
    })
  end

  def from_transport_action_request(
        %TransportActionRequest{} = action_request,
        replay_run_id \\ nil
      ) do
    scope = maybe_put_replay_run_id(transport_action_scope(action_request), replay_run_id)
    payload = maybe_put_replay_run_id(transport_action_payload(action_request), replay_run_id)

    Event.new(%{
      event_id:
        scoped_event_id(
          :transport_action_request,
          action_request.action_request_id,
          replay_run_id
        ),
      mission_id: action_request.mission_id,
      occurred_at: action_request.requested_at,
      recorded_at: action_request.requested_at,
      effective_at: action_request.requested_at,
      category: :comms,
      kind: :transport_action_requested,
      severity: :info,
      actor: replay_actor(replay_run_id),
      subject: %{kind: :transport, id: action_request.capability_instance_id},
      scope: scope,
      causality:
        maybe_put_replay_run_id(
          %{
            correlation_id:
              action_request.command_release_attempt_id ||
                action_request.command_request_id ||
                action_request.action_request_id,
            causation_event_id: action_request.command_release_attempt_id,
            source_record_kind: :transport_action_request,
            source_record_id: action_request.action_request_id
          },
          replay_run_id
        ),
      payload: payload,
      current: payload,
      metadata: maybe_put_replay_run_id(action_request.metadata, replay_run_id)
    })
  end

  def from_transport_timer_event(%TransportTimerEvent{} = timer_event, replay_run_id \\ nil) do
    scope = maybe_put_replay_run_id(transport_timer_scope(timer_event), replay_run_id)
    payload = maybe_put_replay_run_id(transport_timer_payload(timer_event), replay_run_id)

    Event.new(%{
      event_id:
        scoped_event_id(:transport_timer_event, timer_event.timer_event_id, replay_run_id),
      mission_id: timer_event.mission_id,
      occurred_at: timer_event.occurred_at,
      recorded_at: timer_event.occurred_at,
      effective_at: timer_event.occurred_at,
      category: :comms,
      kind: transport_timer_event_kind(timer_event.event_kind),
      severity: :info,
      actor: replay_actor(replay_run_id),
      subject: %{kind: :transport, id: timer_event.capability_instance_id},
      scope: scope,
      causality:
        maybe_put_replay_run_id(
          %{
            correlation_id: "#{timer_event.capability_instance_id}:#{timer_event.timer_key}",
            source_record_kind: :transport_timer_event,
            source_record_id: timer_event.timer_event_id
          },
          replay_run_id
        ),
      payload: payload,
      current: payload,
      metadata: maybe_put_replay_run_id(timer_event.metadata, replay_run_id)
    })
  end

  defp transport_capability_record_kind(:initialized), do: :transport_initialized

  defp transport_capability_record_kind(:transport_event_handled),
    do: :transport_event_handled

  defp transport_capability_record_kind(:control_input_handled),
    do: :transport_control_input_handled

  defp transport_capability_record_kind(:timer_handled), do: :transport_timer_handled

  defp transport_capability_scope(%TransportCapabilityRecord{} = capability_record) do
    %{
      contact_id: capability_record.realized_contact_id,
      realized_contact_id: capability_record.realized_contact_id,
      path_id: capability_record.path_id,
      capability_instance_id: capability_record.capability_instance_id,
      binding_set_id: capability_record.binding_set_id,
      activation_id: capability_record.activation_id,
      timer_key: capability_record.timer_key
    }
    |> compact()
  end

  defp transport_capability_payload(%TransportCapabilityRecord{} = capability_record) do
    Map.merge(transport_capability_scope(capability_record), %{
      transport_record_id: capability_record.transport_record_id,
      family_key: capability_record.family_key,
      binding_set_version: capability_record.binding_set_version,
      partition_affinity: capability_record.partition_affinity,
      partition_value: capability_record.partition_value,
      event_kind: capability_record.event_kind,
      emitted_record_kinds: capability_record.emitted_record_kinds,
      emitted_record_count: capability_record.emitted_record_count,
      action_request_count: capability_record.action_request_count,
      state_snapshot: capability_record.state_snapshot,
      recorded_at: capability_record.recorded_at,
      record_metadata: capability_record.metadata
    })
  end

  defp transport_action_scope(%TransportActionRequest{} = action_request) do
    %{
      contact_id: action_request.realized_contact_id,
      realized_contact_id: action_request.realized_contact_id,
      path_id: action_request.path_id,
      capability_instance_id: action_request.capability_instance_id,
      source_endpoint_ref: action_request.source_endpoint_ref,
      binding_set_id: action_request.binding_set_id,
      activation_id: action_request.activation_id
    }
    |> compact()
  end

  defp transport_action_payload(%TransportActionRequest{} = action_request) do
    Map.merge(transport_action_scope(action_request), %{
      action_request_id: action_request.action_request_id,
      family_key: action_request.family_key,
      binding_set_version: action_request.binding_set_version,
      partition_affinity: action_request.partition_affinity,
      partition_value: action_request.partition_value,
      command_release_attempt_id: action_request.command_release_attempt_id,
      command_request_id: action_request.command_request_id,
      command_name: action_request.command_name,
      signal_phase: action_request.signal_phase,
      action_kind: action_request.action_kind,
      request_document: action_request.request_document,
      requested_at: action_request.requested_at,
      action_metadata: action_request.metadata
    })
  end

  defp transport_timer_event_kind(:scheduled), do: :transport_timer_scheduled
  defp transport_timer_event_kind(:fired), do: :transport_timer_fired
  defp transport_timer_event_kind(:canceled), do: :transport_timer_canceled

  defp transport_timer_scope(%TransportTimerEvent{} = timer_event) do
    %{
      contact_id: timer_event.realized_contact_id,
      realized_contact_id: timer_event.realized_contact_id,
      path_id: timer_event.path_id,
      capability_instance_id: timer_event.capability_instance_id,
      binding_set_id: timer_event.binding_set_id,
      activation_id: timer_event.activation_id,
      timer_key: timer_event.timer_key
    }
    |> compact()
  end

  defp transport_timer_payload(%TransportTimerEvent{} = timer_event) do
    Map.merge(transport_timer_scope(timer_event), %{
      timer_event_id: timer_event.timer_event_id,
      family_key: timer_event.family_key,
      binding_set_version: timer_event.binding_set_version,
      partition_affinity: timer_event.partition_affinity,
      partition_value: timer_event.partition_value,
      event_kind: timer_event.event_kind,
      due_at: timer_event.due_at,
      occurred_at: timer_event.occurred_at,
      timer_metadata: timer_event.metadata
    })
  end
end

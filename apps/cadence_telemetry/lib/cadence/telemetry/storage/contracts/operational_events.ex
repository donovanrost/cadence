defmodule Cadence.Telemetry.Storage.Contracts.OperationalEvents do
  @moduledoc """
  Operational events of telemetry data management (the operational event vocabulary of this feature):
  one `telemetry_observation_marked_*` event per observation-identity decision, built from a
  `Telemetry.Storage.ObservationIdentityDecisionEvent`.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  import Cadence.Platform.OperationalEvents.Contracts.Fields, only: [compact: 1]

  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Telemetry.Storage.Contracts.ObservationIdentityDecisionEvent

  @impl true
  def kinds do
    Enum.map(
      [
        :telemetry_observation_marked_advisory,
        :telemetry_observation_marked_canonical,
        :telemetry_observation_marked_conflict,
        :telemetry_observation_marked_superseded
      ],
      &%{kind: &1, retention: :kept}
    )
  end

  @impl true
  def subject_kinds, do: [:telemetry_point]

  @impl true
  def source_record_kinds, do: [:telemetry_observation_identity_decision_event]

  @spec from_observation_identity_decision_event(ObservationIdentityDecisionEvent.t()) ::
          Event.t()
  def from_observation_identity_decision_event(
        %ObservationIdentityDecisionEvent{} = decision_event
      ) do
    Event.new(%{
      event_id:
        "operational_event:telemetry_observation_identity_decision_event:#{decision_event.decision_event_id}",
      organization_id: decision_event.organization_id,
      mission_id: decision_event.mission_id,
      occurred_at: decision_event.occurred_at,
      recorded_at: decision_event.occurred_at,
      category: :telemetry,
      kind: observation_identity_decision_kind(decision_event.decision),
      severity: observation_identity_decision_severity(decision_event.decision),
      actor: telemetry_actor(decision_event.actor_kind, decision_event.actor_id),
      subject: %{kind: :telemetry_point, id: decision_event.point_id},
      scope: telemetry_data_management_scope(decision_event),
      causality: %{
        correlation_id: decision_event.observation_identity_id,
        source_record_kind: :telemetry_observation_identity_decision_event,
        source_record_id: decision_event.decision_event_id,
        replay_run_id: decision_event.replay_run_id
      },
      payload:
        Map.merge(telemetry_data_management_scope(decision_event), %{
          decision_event_id: decision_event.decision_event_id,
          observation_identity_id: decision_event.observation_identity_id,
          decision: decision_event.decision,
          decision_reason: decision_event.decision_reason,
          evidence_ref: decision_event.evidence_ref
        }),
      previous: decision_event.previous_state,
      current: decision_event.new_state,
      metadata: %{evidence_ref: decision_event.evidence_ref}
    })
  end

  defp observation_identity_decision_kind(:mark_canonical),
    do: :telemetry_observation_marked_canonical

  defp observation_identity_decision_kind(:mark_conflict),
    do: :telemetry_observation_marked_conflict

  defp observation_identity_decision_kind(:mark_superseded),
    do: :telemetry_observation_marked_superseded

  defp observation_identity_decision_kind(:mark_advisory),
    do: :telemetry_observation_marked_advisory

  defp observation_identity_decision_severity(:mark_conflict), do: :warning
  defp observation_identity_decision_severity(_decision), do: :info

  defp telemetry_actor(actor_kind, actor_id) when actor_kind in [:service, "service"],
    do: typed_actor(:service, actor_id)

  defp telemetry_actor(actor_kind, actor_id) when actor_kind in [:replay, "replay"],
    do: typed_actor(:replay, actor_id)

  defp telemetry_actor(_actor_kind, actor_id), do: user_or_system_actor(actor_id)

  defp typed_actor(kind, actor_id) when is_binary(actor_id) and actor_id != "",
    do: %{kind: kind, id: actor_id}

  defp typed_actor(_kind, _actor_id), do: %{kind: :system}

  defp user_or_system_actor(actor_id) when is_binary(actor_id) and actor_id != "",
    do: %{kind: :user, id: actor_id}

  defp user_or_system_actor(_actor_id), do: %{kind: :system}

  defp telemetry_data_management_scope(event) do
    %{
      logical_source: :telemetry,
      data_source_id: Map.get(event, :data_source_id),
      source_binding_id: Map.get(event, :binding_id),
      data_realm: Map.get(event, :realm),
      replay_run_id: Map.get(event, :replay_run_id),
      point_id: Map.get(event, :point_id) || Map.get(event, :observable_id),
      spacecraft_id: Map.get(event, :spacecraft_id)
    }
    |> compact()
  end
end

defmodule Cadence.Telemetry.Limits.Contracts.OperationalEvents do
  @moduledoc """
  Operational events of limit definitions (the operational event vocabulary of this feature):
  one `limit_definition_*` event per lifecycle transition, built from a
  `Limits.DefinitionLifecycleEvent`.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  import Cadence.Platform.OperationalEvents.Contracts.Fields, only: [compact: 1]

  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Telemetry.Limits.Contracts.DefinitionLifecycleEvent

  @impl true
  def kinds do
    Enum.map(
      [
        :limit_definition_activated,
        :limit_definition_disabled,
        :limit_definition_lifecycle_unknown,
        :limit_definition_registered,
        :limit_definition_retired,
        :limit_definition_superseded
      ],
      &%{kind: &1, retention: :kept}
    )
  end

  @impl true
  def subject_kinds, do: [:limit_definition]

  @impl true
  def source_record_kinds, do: [:limit_definition_lifecycle_event]

  @spec from_limit_definition_lifecycle_event(DefinitionLifecycleEvent.t()) :: Event.t()
  def from_limit_definition_lifecycle_event(%DefinitionLifecycleEvent{} = lifecycle_event) do
    Event.new(%{
      event_id:
        "operational_event:limit_definition_lifecycle_event:#{lifecycle_event.limit_definition_lifecycle_event_id}",
      organization_id: lifecycle_event.organization_id,
      mission_id: lifecycle_event.mission_id,
      occurred_at: lifecycle_event.observed_at,
      recorded_at: lifecycle_event.observed_at,
      effective_at: lifecycle_event.active_from,
      category: :limits,
      kind: limit_definition_lifecycle_kind(lifecycle_event.event_type),
      severity: limit_definition_lifecycle_severity(lifecycle_event.event_type),
      actor: %{kind: :system},
      subject: %{kind: :limit_definition, id: lifecycle_event.limit_definition_id},
      scope: limit_definition_lifecycle_scope(lifecycle_event),
      causality: %{
        correlation_id: lifecycle_event.definition_activation_key,
        source_record_kind: :limit_definition_lifecycle_event,
        source_record_id: lifecycle_event.limit_definition_lifecycle_event_id
      },
      payload:
        Map.merge(limit_definition_lifecycle_scope(lifecycle_event), %{
          limit_definition_lifecycle_event_id:
            lifecycle_event.limit_definition_lifecycle_event_id,
          definition_activation_key: lifecycle_event.definition_activation_key,
          event_type: lifecycle_event.event_type,
          limit_definition_id: lifecycle_event.limit_definition_id,
          limit_definition_version: lifecycle_event.limit_definition_version,
          previous_limit_definition_id: lifecycle_event.previous_limit_definition_id,
          previous_limit_definition_version: lifecycle_event.previous_limit_definition_version,
          active_from: lifecycle_event.active_from,
          active_to: lifecycle_event.active_to,
          reason: lifecycle_event.reason,
          lifecycle_payload: lifecycle_event.payload
        }),
      previous: %{
        limit_definition_id: lifecycle_event.previous_limit_definition_id,
        limit_definition_version: lifecycle_event.previous_limit_definition_version
      },
      current: %{
        limit_definition_id: lifecycle_event.limit_definition_id,
        limit_definition_version: lifecycle_event.limit_definition_version,
        active_from: lifecycle_event.active_from,
        active_to: lifecycle_event.active_to,
        reason: lifecycle_event.reason
      },
      metadata: lifecycle_event.payload
    })
  end

  defp limit_definition_lifecycle_kind(:registered), do: :limit_definition_registered
  defp limit_definition_lifecycle_kind(:activated), do: :limit_definition_activated
  defp limit_definition_lifecycle_kind(:superseded), do: :limit_definition_superseded
  defp limit_definition_lifecycle_kind(:disabled), do: :limit_definition_disabled
  defp limit_definition_lifecycle_kind(:retired), do: :limit_definition_retired
  defp limit_definition_lifecycle_kind(:unknown), do: :limit_definition_lifecycle_unknown

  defp limit_definition_lifecycle_severity(:unknown), do: :warning
  defp limit_definition_lifecycle_severity(_event_type), do: :info

  defp limit_definition_lifecycle_scope(%DefinitionLifecycleEvent{} = lifecycle_event) do
    %{
      point_id: lifecycle_event.point_id,
      limit_set_name: lifecycle_event.limit_set_name,
      scope_type: lifecycle_event.scope_type,
      scope_ref: lifecycle_event.scope_ref,
      data_realm: lifecycle_event.realm
    }
    |> compact()
  end
end

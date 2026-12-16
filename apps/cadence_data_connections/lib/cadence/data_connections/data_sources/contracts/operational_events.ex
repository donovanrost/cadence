defmodule Cadence.DataConnections.DataSources.Contracts.OperationalEvents do
  @moduledoc """
  Operational events of source bindings and credentials (the operational event vocabulary of this
  feature): the `source_binding_*` events built from a `DataSources.DataBindingEvent`.
  `source_credential_material_*` are written by `DataSources.Credentials` through `Event.new/1` and
  registered here.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  import Cadence.Platform.OperationalEvents.Contracts.Fields

  alias Cadence.Flight.DataSources.DataBindingEvent
  alias Cadence.Platform.OperationalEvents.Contracts.Event

  @impl true
  def kinds do
    Enum.map(
      [
        :source_binding_changed,
        :source_binding_disabled,
        :source_binding_enabled,
        :source_binding_registered,
        :source_binding_superseded,
        :source_credential_material_resolution_denied,
        :source_credential_material_resolution_failed,
        :source_credential_material_resolved
      ],
      &%{kind: &1, retention: :kept}
    )
  end

  @impl true
  def subject_kinds, do: [:source_binding, :source_credential, :data_source]

  @impl true
  def source_record_kinds, do: [:data_source_binding_event]

  def from_data_binding_event(%DataBindingEvent{} = binding_event) do
    Event.new(%{
      event_id:
        "operational_event:data_source_binding_event:#{binding_event.data_binding_event_id}",
      organization_id: binding_event.organization_id,
      mission_id: binding_event.mission_id,
      occurred_at: binding_event.occurred_at,
      recorded_at: binding_event.occurred_at,
      effective_at: binding_event.occurred_at,
      category: :data_source,
      kind: data_binding_kind(binding_event.event_type),
      severity: data_binding_severity(binding_event.event_type),
      actor: binding_actor(binding_event.actor_id),
      subject: %{kind: :source_binding, id: binding_event.binding_id},
      scope: data_binding_scope(binding_event),
      causality: %{
        correlation_id: binding_event.binding_id,
        source_record_kind: :data_source_binding_event,
        source_record_id: binding_event.data_binding_event_id
      },
      payload: %{
        data_binding_event_id: binding_event.data_binding_event_id,
        binding_id: binding_event.binding_id,
        event_type: binding_event.event_type,
        binding_version: binding_event.current_binding_version,
        logical_source: binding_event.current_logical_source,
        realm: binding_event.current_realm,
        data_source_id: binding_event.current_data_source_id,
        dataset: binding_event.current_dataset,
        priority: binding_event.current_priority,
        active_from: binding_event.current_active_from,
        active_to: binding_event.current_active_to,
        lifecycle_payload: binding_event.payload
      },
      previous: %{
        status: binding_event.previous_status,
        binding_version: binding_event.previous_binding_version,
        logical_source: binding_event.previous_logical_source,
        realm: binding_event.previous_realm,
        data_source_id: binding_event.previous_data_source_id,
        dataset: binding_event.previous_dataset,
        priority: binding_event.previous_priority,
        active_from: binding_event.previous_active_from,
        active_to: binding_event.previous_active_to
      },
      current: %{
        status: binding_event.current_status,
        binding_version: binding_event.current_binding_version,
        logical_source: binding_event.current_logical_source,
        realm: binding_event.current_realm,
        data_source_id: binding_event.current_data_source_id,
        dataset: binding_event.current_dataset,
        priority: binding_event.current_priority,
        active_from: binding_event.current_active_from,
        active_to: binding_event.current_active_to
      },
      metadata: binding_event.payload
    })
  end

  defp data_binding_kind(:registered), do: :source_binding_registered
  defp data_binding_kind(:changed), do: :source_binding_changed
  defp data_binding_kind(:enabled), do: :source_binding_enabled
  defp data_binding_kind(:disabled), do: :source_binding_disabled
  defp data_binding_kind(:superseded), do: :source_binding_superseded

  defp data_binding_severity(event_type) when event_type in [:disabled, :superseded],
    do: :warning

  defp data_binding_severity(_event_type), do: :info

  defp data_binding_scope(%DataBindingEvent{} = binding_event) do
    %{
      logical_source: binding_event.current_logical_source,
      source_binding_id: binding_event.binding_id,
      data_source_id: binding_event.current_data_source_id,
      data_realm: binding_event.current_realm,
      dataset: binding_event.current_dataset
    }
    |> compact()
  end

  defp binding_actor(actor_id) when is_binary(actor_id) and actor_id != "",
    do: %{kind: :user, id: actor_id}

  defp binding_actor(_actor_id), do: %{kind: :system}
end

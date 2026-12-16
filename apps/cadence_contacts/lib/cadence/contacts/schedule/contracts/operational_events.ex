defmodule Cadence.Contacts.Schedule.Contracts.OperationalEvents do
  @moduledoc """
  Operational events of contacts (the operational event vocabulary of this feature).

  Builds the envelope for a scheduled-contact interval, a realized-contact interval and a contact
  action (`contact_window_moved`, `scheduled_contact_canceled`, `realized_contact_ended_early`).
  `contact_scid_mismatch` is written by `Contacts.ScidMismatch` through `Event.new/1` and registered
  here. Payloads carry the contact ids, `starts_at`, `ends_at`, `status` and `lifecycle_state`; the
  contact and timeline readers in Reads read those keys.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  import Cadence.Platform.OperationalEvents.Contracts.Fields, only: [compact: 1]

  alias Cadence.Contacts.Schedule.Contracts.{ContactAction, RealizedContact, ScheduledContact}
  alias Cadence.Platform.OperationalEvents.Contracts.Event

  @impl true
  def kinds do
    [
      %{kind: :scheduled_contact_interval, retention: :kept},
      %{kind: :realized_contact_interval, retention: :kept},
      %{kind: :scheduled_contact_canceled, retention: :kept},
      %{kind: :realized_contact_ended_early, retention: :kept},
      %{kind: :contact_window_moved, retention: :kept},
      %{kind: :contact_scid_mismatch, retention: :kept}
    ]
  end

  @impl true
  def subject_kinds, do: [:contact]

  @impl true
  def source_record_kinds, do: [:contact_action, :scheduled_contact, :realized_contact]

  @spec from_scheduled_contact_interval(ScheduledContact.t(), DateTime.t() | nil) :: Event.t()
  def from_scheduled_contact_interval(%ScheduledContact{} = contact, recorded_at \\ nil) do
    recorded_at = recorded_at || DateTime.utc_now()

    Event.new(%{
      event_id: "operational_event:scheduled_contact_interval:#{contact.scheduled_contact_id}",
      organization_id: contact.organization_id,
      mission_id: contact.mission_id,
      occurred_at: contact.starts_at,
      recorded_at: recorded_at,
      effective_at: contact.starts_at,
      category: :contact,
      kind: :scheduled_contact_interval,
      severity: :info,
      actor: %{kind: :system},
      subject: %{kind: :contact, id: contact.scheduled_contact_id},
      scope: contact_scope(contact.scheduled_contact_id, contact.source_endpoint_refs),
      causality: %{
        correlation_id: contact.scheduled_contact_id,
        source_record_kind: :scheduled_contact,
        source_record_id: contact.scheduled_contact_id
      },
      payload: scheduled_contact_interval_payload(contact),
      current: scheduled_contact_interval_payload(contact),
      metadata: contact.metadata
    })
  end

  @spec from_realized_contact_interval(RealizedContact.t(), DateTime.t() | nil) :: Event.t()
  def from_realized_contact_interval(%RealizedContact{} = contact, recorded_at \\ nil) do
    starts_at = contact.realized_at || contact.initial_time || recorded_at || DateTime.utc_now()
    recorded_at = recorded_at || starts_at

    Event.new(%{
      event_id: "operational_event:realized_contact_interval:#{contact.realized_contact_id}",
      organization_id: contact.organization_id,
      mission_id: contact.mission_id,
      occurred_at: starts_at,
      recorded_at: recorded_at,
      effective_at: starts_at,
      category: :contact,
      kind: :realized_contact_interval,
      severity: :info,
      actor: %{kind: :system},
      subject: %{kind: :contact, id: contact.realized_contact_id},
      scope: contact_scope(contact.realized_contact_id, contact.source_endpoint_refs),
      causality: %{
        correlation_id: contact.realized_contact_id,
        source_record_kind: :realized_contact,
        source_record_id: contact.realized_contact_id
      },
      payload: realized_contact_interval_payload(contact, starts_at),
      current: realized_contact_interval_payload(contact, starts_at),
      metadata: contact.metadata
    })
  end

  @spec from_contact_action(ContactAction.t()) :: Event.t()
  def from_contact_action(%ContactAction{} = contact_action) do
    Event.new(%{
      event_id: "operational_event:contact_action:#{contact_action.contact_action_id}",
      organization_id: contact_action.organization_id,
      mission_id: contact_action.mission_id,
      occurred_at: contact_action.occurred_at,
      recorded_at: contact_action.occurred_at,
      effective_at: contact_action.occurred_at,
      category: :contact,
      kind: contact_action.action_kind,
      severity: contact_action_severity(contact_action.action_kind),
      actor: contact_action_actor(contact_action.actor),
      subject: contact_action_subject(contact_action),
      scope: contact_action_scope(contact_action),
      causality: %{
        correlation_id:
          contact_action.realized_contact_id ||
            contact_action.scheduled_contact_id ||
            contact_action.contact_action_id,
        source_record_kind: :contact_action,
        source_record_id: contact_action.contact_action_id
      },
      payload: contact_action_payload(contact_action),
      current: contact_action_payload(contact_action),
      metadata: contact_action.metadata
    })
  end

  defp contact_scope(contact_id, source_endpoint_refs) do
    %{
      contact_id: contact_id,
      source_endpoint_refs: source_endpoint_refs
    }
    |> compact()
  end

  defp scheduled_contact_interval_payload(%ScheduledContact{} = contact) do
    Map.merge(contact_scope(contact.scheduled_contact_id, contact.source_endpoint_refs), %{
      contact_kind: :scheduled_contact,
      contact_id: contact.scheduled_contact_id,
      scheduled_contact_id: contact.scheduled_contact_id,
      realized_contact_id: contact.realized_contact_id,
      starts_at: contact.starts_at,
      ends_at: contact.ends_at,
      status: contact.lifecycle_state,
      lifecycle_state: contact.lifecycle_state,
      provider_contact_ref: contact.provider_contact_ref,
      contact_intents: contact.contact_intents,
      link_assignment_refs: contact.link_assignment_refs,
      path_template_ids: contact.path_template_ids,
      path_template_refs: contact.path_template_refs
    })
  end

  defp realized_contact_interval_payload(%RealizedContact{} = contact, starts_at) do
    Map.merge(contact_scope(contact.realized_contact_id, contact.source_endpoint_refs), %{
      contact_kind: :realized_contact,
      contact_id: contact.realized_contact_id,
      scheduled_contact_id: contact.scheduled_contact_id,
      realized_contact_id: contact.realized_contact_id,
      starts_at: starts_at,
      realized_at: contact.realized_at,
      initial_time: contact.initial_time,
      ends_at: contact_end_time(contact.metadata),
      status: contact.lifecycle_state,
      lifecycle_state: contact.lifecycle_state,
      clock_mode: contact.clock_mode,
      contact_intents: contact.contact_intents
    })
  end

  defp contact_end_time(metadata) when is_map(metadata) do
    Map.get(metadata, :completed_at) ||
      Map.get(metadata, "completed_at") ||
      Map.get(metadata, :stopped_at) ||
      Map.get(metadata, "stopped_at") ||
      Map.get(metadata, :ended_at) ||
      Map.get(metadata, "ended_at")
  end

  defp contact_end_time(_metadata), do: nil

  defp contact_action_severity(:scheduled_contact_canceled), do: :warning
  defp contact_action_severity(:realized_contact_ended_early), do: :warning
  defp contact_action_severity(_action_kind), do: :info

  defp contact_action_actor(actor) when is_map(actor) and map_size(actor) > 0, do: actor
  defp contact_action_actor(_actor), do: %{kind: :system}

  defp contact_action_subject(%ContactAction{realized_contact_id: realized_contact_id})
       when is_binary(realized_contact_id) and realized_contact_id != "" do
    %{kind: :contact, id: realized_contact_id}
  end

  defp contact_action_subject(%ContactAction{scheduled_contact_id: scheduled_contact_id})
       when is_binary(scheduled_contact_id) and scheduled_contact_id != "" do
    %{kind: :contact, id: scheduled_contact_id}
  end

  defp contact_action_subject(%ContactAction{}), do: nil

  defp contact_action_scope(%ContactAction{} = contact_action) do
    %{
      contact_id: contact_action.realized_contact_id || contact_action.scheduled_contact_id,
      scheduled_contact_id: contact_action.scheduled_contact_id,
      realized_contact_id: contact_action.realized_contact_id
    }
    |> compact()
  end

  defp contact_action_payload(%ContactAction{} = contact_action) do
    Map.merge(contact_action_scope(contact_action), %{
      contact_action_id: contact_action.contact_action_id,
      action_kind: contact_action.action_kind,
      reason: contact_action.reason,
      actor: contact_action.actor,
      occurred_at: contact_action.occurred_at,
      action_metadata: contact_action.metadata
    })
  end
end

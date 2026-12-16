defmodule Cadence.Contacts.Schedule.Contracts.KnownAtom do
  @moduledoc """
  Closed vocabularies of the contact records control writes (lifecycle states, intents, action
  kinds, reservation states): a persisted string becomes its atom, anything else raises.
  """

  @clock_modes %{
    "live" => :live,
    "replay" => :replay
  }

  @realized_contact_lifecycle_states %{
    "defined" => :defined,
    "active" => :active,
    "stopped" => :stopped,
    "completed" => :completed
  }

  @scheduled_contact_lifecycle_states %{
    "scheduled" => :scheduled,
    "realized" => :realized,
    "completed" => :completed,
    "expired" => :expired,
    "canceled" => :canceled
  }

  @contact_intents %{
    "telemetry_downlink" => :telemetry_downlink,
    "command_window" => :command_window,
    "tracking" => :tracking,
    "health_check" => :health_check,
    "maintenance" => :maintenance
  }

  @contact_action_kinds %{
    "scheduled_contact_canceled" => :scheduled_contact_canceled,
    "realized_contact_ended_early" => :realized_contact_ended_early,
    "contact_window_moved" => :contact_window_moved
  }

  @provider_reservation_lifecycle_states %{
    "requesting" => :requesting,
    "pending" => :pending,
    "confirmed" => :confirmed,
    "active" => :active,
    "completed" => :completed,
    "unknown" => :unknown,
    "rejected" => :rejected,
    "canceling" => :canceling,
    "canceled" => :canceled,
    "abandoned_by_archive" => :abandoned_by_archive,
    "failed" => :failed
  }

  @provider_pass_phases %{
    "scheduled" => :scheduled,
    "prepass" => :prepass,
    "pass" => :pass,
    "postpass" => :postpass,
    "closed" => :closed
  }

  @provider_delivery_states %{
    "pending" => :pending,
    "ready" => :ready,
    "connected" => :connected,
    "flowing" => :flowing,
    "degraded" => :degraded,
    "failed" => :failed,
    "ended" => :ended
  }

  @spec clock_mode!(atom() | binary()) :: :live | :replay
  def clock_mode!(value), do: normalize_known_atom!(value, @clock_modes, :clock_mode)

  @spec realized_contact_lifecycle_state!(atom() | binary()) ::
          :defined | :active | :stopped | :completed
  def realized_contact_lifecycle_state!(value) do
    normalize_known_atom!(value, @realized_contact_lifecycle_states, :lifecycle_state)
  end

  @spec scheduled_contact_lifecycle_state!(atom() | binary()) ::
          :scheduled | :realized | :completed | :expired | :canceled
  def scheduled_contact_lifecycle_state!(value) do
    normalize_known_atom!(value, @scheduled_contact_lifecycle_states, :lifecycle_state)
  end

  @spec contact_intent!(atom() | binary()) ::
          :telemetry_downlink | :command_window | :tracking | :health_check | :maintenance
  def contact_intent!(value), do: normalize_known_atom!(value, @contact_intents, :contact_intent)

  @spec contact_action_kind!(atom() | binary()) ::
          :scheduled_contact_canceled | :realized_contact_ended_early | :contact_window_moved
  def contact_action_kind!(value) do
    normalize_known_atom!(value, @contact_action_kinds, :action_kind)
  end

  @spec provider_reservation_lifecycle_state!(atom() | binary()) ::
          :requesting
          | :pending
          | :confirmed
          | :active
          | :completed
          | :unknown
          | :rejected
          | :canceling
          | :canceled
          | :abandoned_by_archive
          | :failed
  def provider_reservation_lifecycle_state!(value) do
    normalize_known_atom!(value, @provider_reservation_lifecycle_states, :lifecycle_state)
  end

  @spec provider_pass_phase!(atom() | binary()) ::
          :scheduled | :prepass | :pass | :postpass | :closed
  def provider_pass_phase!(value) do
    normalize_known_atom!(value, @provider_pass_phases, :pass_phase)
  end

  @spec provider_delivery_state!(atom() | binary()) ::
          :pending | :ready | :connected | :flowing | :degraded | :failed | :ended
  def provider_delivery_state!(value) do
    normalize_known_atom!(value, @provider_delivery_states, :delivery_state)
  end

  defp normalize_known_atom!(value, mapping, field) when is_atom(value) do
    if value in Map.values(mapping) do
      value
    else
      raise ArgumentError, "unsupported #{field}: #{inspect(value)}"
    end
  end

  defp normalize_known_atom!(value, mapping, field) when is_binary(value) do
    case Map.fetch(mapping, value) do
      {:ok, normalized} ->
        normalized

      :error ->
        raise ArgumentError, "unsupported #{field}: #{inspect(value)}"
    end
  end

  defp normalize_known_atom!(value, _mapping, field) do
    raise ArgumentError, "unsupported #{field}: #{inspect(value)}"
  end
end

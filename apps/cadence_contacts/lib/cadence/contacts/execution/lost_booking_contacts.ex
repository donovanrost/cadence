defmodule Cadence.Contacts.Execution.LostBookingContacts do
  @moduledoc """
  What a lost booking does to its contact. Execution registers this as the first
  `Cadence.Contacts.Bookings.Contracts.BookingOutcomeListener`, so a reservation the provider no
  longer holds (canceled, the provider's own failed status, an attested booking it rejected) cancels
  its scheduled contact before Contact planning fails the plan item. Bookings sits below Execution
  and cannot cancel the contact itself.

  Registered in `config :cadence_contacts, :booking_outcome_listeners` (root block and Control's
  `test.exs`), ahead of Contact planning's listener: the order is the order of effects.
  """

  @behaviour Cadence.Contacts.Bookings.Contracts.BookingOutcomeListener

  alias Cadence.Contacts.Bookings.Contracts.ProviderReservation
  alias Cadence.Contacts.Execution
  alias Cadence.Contacts.Schedule
  alias Cadence.Contacts.Schedule.Contracts.{RealizedContact, ScheduledContact}

  @impl true
  def booking_settled(%ProviderReservation{}), do: :ok

  @impl true
  def booking_lost(%ProviderReservation{} = reservation),
    do: cancel_scheduled_contact(reservation)

  # Cancels the contact while nothing runs on it: still 'scheduled', or realized but not started
  # (:defined, which is also where a failed start stays; its realized contact closes with it). Any
  # other realized state (active, or already stopped or completed) is left as it is: a running one
  # keeps running to its LOS and settles normally, so data already arriving isn't cut (director
  # 11-14), and an ended one has nothing to close.
  defp cancel_scheduled_contact(%ProviderReservation{lifecycle_state: state} = reservation) do
    case Schedule.fetch_scheduled_contact(
           reservation.organization_id,
           reservation.mission_id,
           reservation.scheduled_contact_id
         ) do
      {:ok, %ScheduledContact{lifecycle_state: :scheduled}} ->
        cancel_for_provider(reservation, state)

      {:ok, %ScheduledContact{lifecycle_state: :realized} = scheduled} ->
        if realized_running?(scheduled),
          do: :ok,
          else: cancel_for_provider(reservation, state)

      {:ok, _ended_or_canceled} ->
        :ok

      {:error, :scheduled_contact_not_found} ->
        :ok
    end
  end

  defp cancel_for_provider(reservation, state) do
    case Execution.cancel_scheduled_contact(
           reservation.organization_id,
           reservation.mission_id,
           reservation.scheduled_contact_id,
           actor: %{"kind" => "system", "id" => "provider_reservation_reconciler"},
           reason: "provider_#{state}",
           # ux U56: the history line quotes the provider's own words, or words a known code.
           metadata:
             Map.merge(
               %{
                 "cause" => "provider_#{state}",
                 "provider_reservation_id" => reservation.provider_reservation_id
               },
               ProviderReservation.provider_reason(reservation)
             )
         ) do
      {:ok, _contact} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp realized_running?(%ScheduledContact{realized_contact_id: nil}), do: false

  defp realized_running?(%ScheduledContact{} = scheduled) do
    case Schedule.fetch_realized_contact(
           scheduled.organization_id,
           scheduled.mission_id,
           scheduled.realized_contact_id
         ) do
      {:ok, %RealizedContact{lifecycle_state: :defined}} -> false
      {:ok, %RealizedContact{}} -> true
      {:error, _not_found} -> false
    end
  end
end

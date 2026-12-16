defmodule Cadence.Contacts.Bookings.Contracts.BookingOutcomeListener do
  @moduledoc """
  What another area does when a provider's answer settles or loses a booking.

  Contacts owns the reservation; whoever holds something bound to it (today Contact planning's
  execution items) implements this behaviour and is registered in the composition. Contacts calls
  the listeners synchronously, in the caller's process, at the points where the reservation's
  outcome is applied, never through the event bus or a job. A listener's own writes each run in
  their own transaction, which joins any transaction the caller already holds, exactly as the
  plan-side writes did when Contacts called them directly. The first `{:error, reason}` stops the
  listeners and is returned to the caller.

  Inversion (DEC-SP-4): config :cadence_contacts, :booking_outcome_listeners
  """

  alias Cadence.Contacts.Bookings.Contracts.ProviderReservation

  @doc "The provider confirmed, rejected or failed the booking: settle what waited on its answer."
  @callback booking_settled(ProviderReservation.t()) :: :ok | {:error, term()}

  @doc "The provider no longer holds a booking that had been reserved: fail what was bound to it."
  @callback booking_lost(ProviderReservation.t()) :: :ok | {:error, term()}
end

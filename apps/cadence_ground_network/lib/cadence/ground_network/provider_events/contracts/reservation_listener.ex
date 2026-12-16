defmodule Cadence.GroundNetwork.ProviderEvents.Contracts.ReservationListener do
  @moduledoc """
  What another area does with a claimed provider event: correlate it to a reservation and
  reconcile it with the provider's authoritative answer.

  Ground network owns the durable inbox; Contacts owns the reservations and implements this
  behaviour. It is called synchronously, in the processor's process.

  Inversion (DEC-SP-4): config :cadence_ground_network, :reservation_listener
  """

  @type outcome ::
          {:ok, map()}
          | {:quarantine, term()}
          | {:retry, term()}
          | {:error, term()}

  @doc "Reconcile the reservation the `entry` refers to; the outcome says how the inbox completes it."
  @callback reconcile_provider_event(entry :: map(), opts :: keyword()) :: outcome()
end

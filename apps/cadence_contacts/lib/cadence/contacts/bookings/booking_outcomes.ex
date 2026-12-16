defmodule Cadence.Contacts.Bookings.BookingOutcomes do
  @moduledoc """
  Tells the registered listeners
  (`Cadence.Contacts.Bookings.Contracts.BookingOutcomeListener`) that a booking was settled or lost,
  in registration order, synchronously in the caller's process. The first error stops the rest and
  is returned. Listeners come from `config :cadence_contacts, :booking_outcome_listeners`.
  """

  alias Cadence.Contacts.Bookings.Contracts.ProviderReservation

  @doc "Announces that the provider's answer settled `reservation`."
  @spec settled(ProviderReservation.t()) :: :ok | {:error, term()}
  def settled(%ProviderReservation{} = reservation), do: each(& &1.booking_settled(reservation))

  @doc "Announces that the provider no longer holds `reservation`."
  @spec lost(ProviderReservation.t()) :: :ok | {:error, term()}
  def lost(%ProviderReservation{} = reservation), do: each(& &1.booking_lost(reservation))

  defp each(call) do
    Enum.reduce_while(listeners(), :ok, fn listener, :ok ->
      case call.(listener) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp listeners, do: Application.get_env(:cadence_contacts, :booking_outcome_listeners, [])
end

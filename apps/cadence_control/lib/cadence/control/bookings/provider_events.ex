defmodule Cadence.Control.Bookings.ProviderEvents do
  @moduledoc """
  Control-plane handoff from provider events to authoritative Contact state.

  Ground Networks owns durable event delivery. This service owns correlation to
  a provider reservation and reconciliation of the resulting Contacts state. Registered as the
  `ProviderEvents.Contracts.ReservationListener`.
  """

  @behaviour Cadence.Control.ProviderEvents.Contracts.ReservationListener

  alias Cadence.Control.Bookings.Contracts.ProviderReservation
  alias Cadence.Control.Bookings.{ProviderReservationReconciler, ProviderReservations}

  @type outcome :: Cadence.Control.ProviderEvents.Contracts.ReservationListener.outcome()

  @impl true
  def reconcile_provider_event(entry, opts \\ []) when is_map(entry) and is_list(opts) do
    with {:ok, reservation} <- correlate(entry) do
      reconcile(entry, reservation, opts)
    end
  end

  defp reconcile(entry, reservation, opts) do
    with {:ok, reconciled} <-
           ProviderReservationReconciler.reconcile_reservation(reservation, provider_opts(opts)),
         :ok <- after_reconcile(entry, reconciled, opts) do
      {:ok, resolution(reconciled)}
    else
      # The event asked for an authoritative read, and it happened: the provider's answer failed
      # Cadence's check, and that's recorded on the reservation (failed, provisional, polled by
      # the reconciler until its pass ends). The event is done, processed with that resolution; a
      # retry would read the same answer forever (director 11-14), and quarantine would ask an
      # operator to act on an event when the problem is the booking's configuration.
      {:error, %ProviderReservation{} = reservation, {:provider_configuration_failure, _reason}} ->
        {:ok, resolution(reservation)}

      {:error, :mission_provider_archived} ->
        {:ok, Map.put(resolution(reservation), :ignored_reason, "mission_provider_archived")}

      {:error, %ProviderReservation{}, reason} ->
        {:retry, reason}

      {:error, :injected_after_domain_commit} = injected ->
        injected

      {:error, reason} ->
        {:retry, reason}
    end
  end

  defp correlate(entry) do
    case ProviderReservations.resolve_provider_event(
           entry.organization_id,
           entry.provider_account_id,
           entry.provider_account_version,
           entry.resource_id,
           entry.client_reference
         ) do
      {:ok, _reservation} = found -> found
      {:error, reason} -> {:quarantine, reason}
    end
  end

  defp after_reconcile(entry, reservation, opts) do
    case Keyword.get(opts, :after_reconcile) do
      callback when is_function(callback, 2) -> callback.(entry, reservation)
      _other -> :ok
    end
  end

  defp resolution(reservation) do
    %{
      mission_id: reservation.mission_id,
      provider_id: reservation.provider_id,
      provider_reservation_id: reservation.provider_reservation_id,
      scheduled_contact_id: reservation.scheduled_contact_id
    }
  end

  defp provider_opts(opts) do
    Keyword.drop(opts, [
      :after_reconcile,
      :limit,
      :max_concurrency,
      :name,
      :now,
      :process_interval_ms,
      :processing_timeout_ms,
      :worker_ref
    ])
  end
end

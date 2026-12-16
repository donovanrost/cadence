defmodule Cadence.GroundNetwork.TestListeners do
  @moduledoc """
  Stands in for the three listeners Contacts implements for Ground network
  (`Cadence.GroundNetwork.Providers.Contracts.GrantRevocationListener`,
  `Cadence.GroundNetwork.ProviderEvents.Contracts.ReservationListener` and
  `Cadence.GroundNetwork.MissionProviders.Contracts.ArchiveListener`), which this app cannot see:
  a deployment where nothing is booked through a provider. A grant revocation marks no
  reservation, an archive finds none to stop, and a provider event refers to none. The root's
  config names the real modules.
  """

  @behaviour Cadence.GroundNetwork.MissionProviders.Contracts.ArchiveListener
  @behaviour Cadence.GroundNetwork.ProviderEvents.Contracts.ReservationListener
  @behaviour Cadence.GroundNetwork.Providers.Contracts.GrantRevocationListener

  @impl true
  def mark_reservations_for_review(_grant, _now), do: {:ok, 0}

  @impl true
  def reconcile_provider_event(_entry, _opts), do: {:ok, %{}}

  @impl true
  def prepare(_provider, _leave_live?, _audit), do: {:ok, {[], []}}

  @impl true
  def contacts_archived(_contacts), do: :ok
end

defmodule Cadence.Contacts.Bookings.ProviderGrants do
  @moduledoc """
  Control-plane handoff from provider grant changes to affected reservations.

  Provider configuration owns grant revocation. Contacts owns the durable
  reservation review state that must reflect that revocation. Registered as the
  `Providers.Contracts.GrantRevocationListener`.
  """

  @behaviour Cadence.GroundNetwork.Providers.Contracts.GrantRevocationListener

  alias Cadence.Contacts.Bookings.ProviderReservations

  @impl true
  def mark_reservations_for_review(grant, %DateTime{} = now) when is_map(grant) do
    ProviderReservations.mark_provider_grant_for_review(grant, now)
  end
end

defmodule Cadence.Platform.Accounts.Contracts.InvitationDelivery do
  @moduledoc """
  Delivery port for organization invitations; the adapter supplies public URLs and mail transport.
  `Cadence.Platform.Accounts.deliver_invitation/3` calls the configured adapter.

  Inversion (DEC-SP-4): config :cadence_platform, :organization_invitation_delivery
  """

  @callback deliver(struct(), struct(), binary()) :: {:ok, term()} | {:error, term()}
end

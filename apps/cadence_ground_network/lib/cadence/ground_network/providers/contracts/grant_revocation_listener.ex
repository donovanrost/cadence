defmodule Cadence.GroundNetwork.Providers.Contracts.GrantRevocationListener do
  @moduledoc """
  What another area does when an account's mission grant is revoked.

  Ground network owns the grant; Contacts owns the reservations booked through it and implements
  this behaviour. It is called synchronously, in the caller's process, right after the revocation
  is recorded; an `{:error, reason}` is returned to the caller.

  Inversion (DEC-SP-4): config :cadence_ground_network, :grant_revocation_listener
  """

  @doc "The grant was revoked at `now`: mark the reservations booked through it for review. Answers how many."
  @callback mark_reservations_for_review(grant :: map(), now :: DateTime.t()) ::
              {:ok, non_neg_integer()} | {:error, term()}
end

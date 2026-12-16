defmodule Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.Generations do
  @moduledoc """
  The certificate generations a delivery listener may judge for a binding's credential. The
  statement joins the tables of several features of the area, so a read feature implements it
  (`ProviderDeliveryGenerations`: only a read feature may read another feature's tables, and a read
  feature is not referenced by a non-read one) and `ProviderDeliveryCredentials` calls it through
  config.

  Inversion (DEC-SP-4): config :cadence_ground_network, :provider_delivery_generations
  """

  alias Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.CredentialGeneration

  @callback generations(String.t(), String.t(), String.t(), String.t(), String.t()) ::
              {:ok, [CredentialGeneration.t()]} | {:error, :delivery_binding_unavailable}
end

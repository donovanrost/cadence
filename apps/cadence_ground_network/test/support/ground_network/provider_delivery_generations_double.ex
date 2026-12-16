defmodule Cadence.TestSupport.ProviderDeliveryGenerationsDouble do
  @moduledoc """
  Stands in for the delivery listener's generations statement (the Reads implementation of
  `ProviderDeliveryCredentials.Contracts.Generations`), which this app cannot see: every binding is
  unavailable. The root's config names the real module.
  """

  @behaviour Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.Generations

  @impl true
  def generations(_org, _mission, _provider, _binding, _ref),
    do: {:error, :delivery_binding_unavailable}
end

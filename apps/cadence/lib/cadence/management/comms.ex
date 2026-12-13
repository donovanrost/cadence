defmodule Cadence.Management.Comms do
  @moduledoc """
  Scoped, read-only questions about a mission's delivery bindings.

  A delivery binding is a provider-managed transport. `transport/3` is the current active version
  of one, for the listener authorization control derives. `check_binding/5` asks whether the
  binding has a live credential generation (a transport version is not materialized into a TLS
  listener without one).
  """

  alias Cadence.Management.Comms.Contracts.ListenerTransport
  alias Cadence.Management.ProviderDeliveryCredentials
  alias Cadence.Management.ProviderDeliveryCredentials.Contracts.CredentialGeneration
  alias Cadence.Platform.Persistence.JsonDocument
  alias Cadence.Platform.Repo

  @timeout 5_000

  @doc "The binding's current transport version when it is active, else `{:error, :wrong_binding}`."
  @spec transport(binary(), binary(), binary()) ::
          {:ok, ListenerTransport.t()} | {:error, :wrong_binding}
  def transport(org, mission, binding) do
    case Repo.query(
           """
           SELECT lifecycle_state, origin, mission_provider_id, configuration
           FROM comms_transports
           WHERE organization_id = $1 AND mission_id = $2 AND transport_id = $3
           ORDER BY version DESC
           LIMIT 1
           """,
           [org, mission, binding],
           timeout: @timeout
         ) do
      {:ok, %{rows: [["active", origin, provider, configuration]]}} ->
        {:ok,
         %ListenerTransport{
           origin: origin,
           mission_provider_id: provider,
           configuration: JsonDocument.unwrap_value(configuration)
         }}

      _unavailable ->
        {:error, :wrong_binding}
    end
  end

  @doc """
  `:ok` when the binding's credential is live: an active provider and grant and an unexpired
  generation. Anything else is `{:error, :delivery_binding_unavailable}`.
  """
  @spec check_binding(term(), term(), term(), term(), term()) ::
          :ok | {:error, :delivery_binding_unavailable}
  def check_binding(org, mission, provider, binding, ref)
      when is_binary(org) and is_binary(mission) and is_binary(provider) and is_binary(binding) and
             is_binary(ref) do
    with {:ok, leaves} <-
           ProviderDeliveryCredentials.generations(org, mission, provider, binding, ref) do
      now = DateTime.utc_now()

      if Enum.any?(leaves, &CredentialGeneration.live?(&1, now)),
        do: :ok,
        else: {:error, :delivery_binding_unavailable}
    end
  end

  def check_binding(_org, _mission, _provider, _binding, _ref),
    do: {:error, :delivery_binding_unavailable}
end

defmodule Cadence.GroundNetwork.DeliveryListeners.Eligibility do
  @moduledoc """
  Whether a listening delivery binding may accept peers, as a pure decision over values.

  This is the rule the inbound listener used to evaluate against management rows on every
  refresh: the binding must still be an active provider-managed transport of the same provider
  asking for the same delivery mode, the same credential, host and port, and (for mTLS) hold
  credential generations. It reads nothing; `Cadence.GroundNetwork.DeliveryListeners` reads the rows and
  passes them in. The answer is the `ListenerAuthorization` data applies.
  """

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.{
    ListenerAuthorization,
    ListenerBinding,
    ListenerLeaf
  }

  alias Cadence.GroundNetwork.Comms.Contracts.ListenerTransport
  alias Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.CredentialGeneration

  # Control renews every 30 s; the lease is twice that (a lost renewal never drops a peer, two do).
  @lease_ms 60_000

  @type transport :: {:ok, ListenerTransport.t()} | {:error, term()}
  @type generations :: {:ok, [CredentialGeneration.t()]} | {:error, term()} | nil

  @doc "The lease every authorization carries, in milliseconds."
  @spec lease_ms() :: pos_integer()
  def lease_ms, do: @lease_ms

  @doc """
  The authorization for `binding` given its transport and credential generations, issued at
  `now`. `generations` is read only for an mTLS binding.
  """
  @spec evaluate(ListenerBinding.t(), transport(), generations(), DateTime.t()) ::
          ListenerAuthorization.t()
  def evaluate(%ListenerBinding{} = binding, transport, generations, %DateTime{} = now) do
    {verdict, leaves} =
      case decide(binding, transport) do
        :bound -> leaves(generations)
        decided -> decided
      end

    {:ok, authorization} =
      ListenerAuthorization.new(%{
        organization_id: binding.organization_id,
        mission_id: binding.mission_id,
        delivery_binding_id: binding.delivery_binding_id,
        credential_ref: binding.credential_ref,
        issued_at: now,
        lease_ms: @lease_ms,
        verdict: verdict,
        leaves: leaves
      })

    authorization
  end

  @doc """
  Whether `evaluate/4` needs the credential generations for this transport: only an mTLS binding
  that is bound to it. Reading them is a database round trip, so control skips it otherwise.
  """
  @spec reads_generations?(ListenerBinding.t(), transport()) :: boolean()
  def reads_generations?(%ListenerBinding{} = binding, transport),
    do: decide(binding, transport) == :bound

  defp decide(%ListenerBinding{mode: :plaintext}, {:ok, %ListenerTransport{} = transport}) do
    case document(transport) do
      %{"delivery_auth" => "mtls"} -> {{:ineligible, :mode_mismatch}, %{}}
      _plaintext -> {:eligible, %{}}
    end
  end

  defp decide(%ListenerBinding{mode: :mtls} = binding, {:ok, %ListenerTransport{} = transport}) do
    config = document(transport)

    cond do
      config == :unreadable -> {{:ineligible, :wrong_binding}, %{}}
      config["delivery_auth"] != "mtls" -> {{:ineligible, :mode_mismatch}, %{}}
      bound?(binding, transport, config) -> :bound
      true -> {{:ineligible, :wrong_binding}, %{}}
    end
  end

  defp decide(_binding, _transport), do: {{:ineligible, :wrong_binding}, %{}}

  # A configuration that is not a document answers no question, so it asks for no mode.
  defp document(%ListenerTransport{configuration: configuration}) when is_map(configuration),
    do: configuration

  defp document(%ListenerTransport{}), do: :unreadable

  defp bound?(binding, transport, config) do
    transport.origin == "provider_managed" and
      transport.mission_provider_id == binding.provider_id and
      config["delivery_credential_ref"] == binding.credential_ref and
      config["host"] == binding.host and config["port"] == binding.port
  end

  defp leaves({:ok, generations}) do
    {:eligible,
     Map.new(generations, fn generation ->
       {generation.fingerprint, leaf(generation)}
     end)}
  end

  defp leaves(_unavailable), do: {{:ineligible, :wrong_binding}, %{}}

  defp leaf(%CredentialGeneration{state: "revoked"} = generation),
    do: %ListenerLeaf{
      fingerprint: generation.fingerprint,
      generation: generation.generation,
      state: :revoked,
      valid_until: nil
    }

  defp leaf(%CredentialGeneration{} = generation),
    do: %ListenerLeaf{
      fingerprint: generation.fingerprint,
      generation: generation.generation,
      state: :live,
      valid_until: CredentialGeneration.valid_until(generation)
    }
end

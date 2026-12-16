defmodule Cadence.DataFixtures.ListenerAuthorizations do
  @moduledoc """
  Builds the exact values a listening adapter is started with, and the client certificates that
  connect to it, without any management row: data tests state what control would have handed down.
  """

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.{
    ListenerAuthorization,
    ListenerLeaf,
    UpdateListenerAuthorization
  }

  # Fixed, so equal leaves hash equal.
  @far_future ~U[2100-01-01 00:00:00.000000Z]
  @p256 {:namedCurve, {1, 2, 840, 10_045, 3, 1, 7}}

  @doc """
  A client certificate signed by `material.client_ca_*` (as `DevelopmentDeliveryTLS.generate/0`
  returns it): `%{certificate: der, key: {type, der}, fingerprint: lower-case hex}`.
  """
  def client(material) do
    [{:Certificate, ca_der, :not_encrypted}] = :public_key.pem_decode(material.client_ca_pem)

    [{:ECPrivateKey, key_der, :not_encrypted}] =
      :public_key.pem_decode(material.client_ca_key_pem)

    root = %{cert: ca_der, key: :public_key.der_decode(:ECPrivateKey, key_der)}
    issued = :public_key.pkix_test_data(%{root: root, peer: [key: @p256, digest: :sha256]})

    %{
      certificate: issued[:cert],
      key: issued[:key],
      fingerprint: Base.encode16(:crypto.hash(:sha256, issued[:cert]), case: :lower)
    }
  end

  @doc "A live leaf for `client`, valid until 2100 unless `valid_until` says otherwise."
  def leaf(client, opts \\ []) do
    state = Keyword.get(opts, :state, :live)

    %ListenerLeaf{
      fingerprint: client.fingerprint,
      generation: Keyword.get(opts, :generation, 1),
      state: state,
      valid_until:
        if(state == :live,
          do: Keyword.get(opts, :valid_until, @far_future),
          else: nil
        )
    }
  end

  @doc """
  An authorization for one binding. Options: `:organization_id`, `:mission_id`,
  `:delivery_binding_id`, `:credential_ref`, `:leaves` (a list), `:verdict`, `:issued_at`,
  `:lease_ms`.
  """
  def authorization(opts) do
    leaves = Keyword.get(opts, :leaves, [])

    {:ok, authorization} =
      ListenerAuthorization.new(%{
        organization_id: Keyword.fetch!(opts, :organization_id),
        mission_id: Keyword.fetch!(opts, :mission_id),
        delivery_binding_id: Keyword.fetch!(opts, :delivery_binding_id),
        credential_ref: Keyword.fetch!(opts, :credential_ref),
        issued_at: Keyword.get(opts, :issued_at, DateTime.utc_now()),
        lease_ms: Keyword.get(opts, :lease_ms, 60_000),
        verdict: Keyword.get(opts, :verdict, :eligible),
        leaves: Map.new(leaves, &{&1.fingerprint, &1})
      })

    authorization
  end

  @doc "The push that delivers `authorization` to the adapter at the given address."
  def update(authorization, address) do
    %UpdateListenerAuthorization{
      request_id: UpdateListenerAuthorization.request_id(authorization),
      organization_id: authorization.organization_id,
      mission_id: authorization.mission_id,
      realized_contact_id: Keyword.fetch!(address, :realized_contact_id),
      path_id: Keyword.fetch!(address, :path_id),
      provider_binding_id: Keyword.fetch!(address, :provider_binding_id),
      authorization: authorization
    }
  end
end

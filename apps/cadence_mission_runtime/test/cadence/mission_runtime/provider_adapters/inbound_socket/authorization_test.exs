defmodule Cadence.MissionRuntime.ProviderAdapters.InboundSocket.AuthorizationTest do
  use ExUnit.Case, async: true

  alias Cadence.DataFixtures.ListenerAuthorizations, as: Fixtures
  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerAuthorizationApplied
  alias Cadence.MissionRuntime.ProviderAdapters.InboundSocket.Authorization
  alias Cadence.MissionRuntime.ProviderAdapters.TCPSocket.Configuration
  alias Cadence.Platform.Secrets.DevelopmentDeliveryTLS

  @org "org_1"
  @mission "mission_1"
  @binding "transport_1"
  @ref "cred_1"
  @address [realized_contact_id: "contact_1", path_id: "path_1", provider_binding_id: "profile_1"]

  setup_all do
    material = DevelopmentDeliveryTLS.generate()
    %{client: Fixtures.client(material), other: Fixtures.client(material)}
  end

  defp config(overrides \\ %{}) do
    Configuration.normalize(
      Map.merge(
        %{
          "mode" => "listen",
          "host" => "127.0.0.1",
          "port" => 4100,
          "delivery_auth" => "mtls",
          "delivery_credential_ref" => @ref,
          "ingress_protocol_family" => :tm
        },
        overrides
      )
    )
  end

  defp metadata,
    do: %{
      "transport_origin" => "provider_managed",
      "mission_provider_id" => "provider_1",
      "materialized_from_transport_id" => @binding
    }

  defp authorization(client, opts \\ []) do
    Fixtures.authorization(
      Keyword.merge(
        [
          organization_id: @org,
          mission_id: @mission,
          delivery_binding_id: @binding,
          credential_ref: @ref,
          leaves: [Fixtures.leaf(client)]
        ],
        opts
      )
    )
  end

  defp start!(initial), do: start!(:mtls, config(), initial)

  defp start!(mode, config, initial) do
    {:ok, policy} = Authorization.start(mode, @org, @mission, metadata(), config, initial)
    policy
  end

  defp install(policy, authorization) do
    {:ok, %ListenerAuthorizationApplied{} = applied} =
      Authorization.install(policy, Fixtures.update(authorization, @address))

    applied
  end

  describe "start/6" do
    test "a listener that is not provider-managed needs no policy for plaintext and refuses mTLS" do
      assert {:ok, nil} =
               Authorization.start(:plaintext, @org, @mission, %{}, config(), nil)

      assert {:error, :wrong_binding} =
               Authorization.start(:mtls, @org, @mission, %{}, config(), nil)
    end

    test "a managed binding without an authorization fails closed" do
      assert {:error, :wrong_binding} =
               Authorization.start(:mtls, @org, @mission, metadata(), config(), nil)
    end

    test "an ineligible verdict fails the start with its reason", %{client: client} do
      for reason <- [:wrong_binding, :mode_mismatch] do
        initial = authorization(client, verdict: {:ineligible, reason}, leaves: [])

        assert {:error, ^reason} =
                 Authorization.start(:mtls, @org, @mission, metadata(), config(), initial)
      end
    end

    test "an authorization for another binding or credential is refused", %{client: client} do
      for override <- [[delivery_binding_id: "transport_2"], [credential_ref: "cred_2"]] do
        assert {:error, :wrong_binding} =
                 Authorization.start(
                   :mtls,
                   @org,
                   @mission,
                   metadata(),
                   config(),
                   authorization(client, override)
                 )
      end
    end

    test "an initial authorization whose lease already lapsed waits for control", %{
      client: client
    } do
      issued = DateTime.add(DateTime.utc_now(), -120, :second)
      policy = start!(authorization(client, issued_at: issued, lease_ms: 60_000))

      assert {:error, :stale_index} = Authorization.authorize(policy, client.fingerprint)
      assert {:error, :stale_index} = Authorization.listener_ready(policy)

      assert Authorization.status(policy, %{
               realized_contact_id: "c",
               path_id: "p",
               provider_binding_id: "b"
             }).held == nil

      assert %{effect: :installed} = install(policy, authorization(client))
      assert {:ok, _identity} = Authorization.authorize(policy, client.fingerprint)
    end
  end

  describe "authorize/2" do
    test "names the generation of a live leaf", %{client: client} do
      policy = start!(authorization(client))

      assert {:ok,
              %{
                "provider_binding_id" => @binding,
                "client_certificate_fingerprint" => fingerprint,
                "client_certificate_generation" => 1
              }} = Authorization.authorize(policy, client.fingerprint)

      assert fingerprint == client.fingerprint
    end

    test "refuses an unknown, revoked or expired leaf", %{client: client, other: other} do
      past = DateTime.add(DateTime.utc_now(), -1, :second)

      policy =
        start!(
          authorization(client,
            leaves: [
              Fixtures.leaf(client, state: :revoked),
              Fixtures.leaf(other, valid_until: past)
            ]
          )
        )

      assert {:error, :revoked} = Authorization.authorize(policy, client.fingerprint)
      assert {:error, :expired} = Authorization.authorize(policy, other.fingerprint)
      assert {:error, :unknown_leaf} = Authorization.authorize(policy, "00")
    end

    test "a plaintext policy refuses a certificate" do
      policy =
        start!(
          :plaintext,
          config(%{"delivery_auth" => "plaintext", "delivery_credential_ref" => nil}),
          plaintext_auth()
        )

      assert {:error, :wrong_binding} = Authorization.authorize(policy, "00")
      assert :ok = Authorization.stream_allowed?(policy, nil)
    end

    test "the index is trusted only for its lease", %{client: client} do
      policy = start!(authorization(client, lease_ms: 40))
      assert {:ok, _identity} = Authorization.authorize(policy, client.fingerprint)

      Process.sleep(60)
      assert {:error, :stale_index} = Authorization.authorize(policy, client.fingerprint)

      assert %{effect: :renewed} = install(policy, authorization(client, lease_ms: 40))
      assert {:ok, _identity} = Authorization.authorize(policy, client.fingerprint)
    end
  end

  describe "install/2" do
    test "installs a changed basis, renews an equal one and reports what it did", %{
      client: client,
      other: other
    } do
      first = authorization(client)
      policy = start!(first)

      renewal = authorization(client, issued_at: DateTime.add(first.issued_at, 1, :second))
      assert renewal.content_sha256 == first.content_sha256
      assert %{effect: :renewed, content_sha256: sha} = install(policy, renewal)
      assert sha == first.content_sha256

      changed =
        authorization(client,
          leaves: [Fixtures.leaf(client), Fixtures.leaf(other, generation: 2)],
          issued_at: DateTime.add(first.issued_at, 2, :second)
        )

      assert %{effect: :installed, request_id: request_id} = install(policy, changed)
      assert request_id =~ changed.content_sha256

      assert {:ok, %{"client_certificate_generation" => 2}} =
               Authorization.authorize(policy, other.fingerprint)

      status = Authorization.status(policy, Map.new(@address))
      assert status.held.content_sha256 == changed.content_sha256
      assert status.held.issued_at == changed.issued_at
      assert status.held.lease_remaining_ms > 0
      assert status.binding.delivery_binding_id == @binding
      assert status.adapter_key == :tcp_socket
    end

    test "ignores an older push but keeps what it revokes", %{client: client, other: other} do
      held = authorization(client, issued_at: DateTime.utc_now())
      policy = start!(held)

      older =
        authorization(client,
          leaves: [Fixtures.leaf(client), Fixtures.leaf(other, state: :revoked)],
          issued_at: DateTime.add(held.issued_at, -10, :second)
        )

      assert %{effect: :ignored_older} = install(policy, older)

      assert Authorization.status(policy, Map.new(@address)).held.content_sha256 ==
               held.content_sha256

      assert {:ok, _identity} = Authorization.authorize(policy, client.fingerprint)

      newer =
        authorization(client,
          leaves: [Fixtures.leaf(client), Fixtures.leaf(other)],
          issued_at: DateTime.add(held.issued_at, 10, :second)
        )

      assert %{effect: :installed} = install(policy, newer)
      assert {:error, :revoked} = Authorization.authorize(policy, other.fingerprint)
      assert {:ok, _identity} = Authorization.authorize(policy, client.fingerprint)
    end

    test "a revoked fingerprint is never granted again", %{client: client} do
      first = authorization(client)
      policy = start!(first)

      revoked =
        authorization(client,
          leaves: [Fixtures.leaf(client, state: :revoked)],
          issued_at: DateTime.add(first.issued_at, 1, :second)
        )

      assert %{effect: :installed} = install(policy, revoked)
      assert {:error, :revoked} = Authorization.authorize(policy, client.fingerprint)

      for seconds <- [-5, 2, 60] do
        live = authorization(client, issued_at: DateTime.add(first.issued_at, seconds, :second))
        install(policy, live)
        assert {:error, :revoked} = Authorization.authorize(policy, client.fingerprint)
      end
    end

    test "an authorization for another binding changes nothing", %{client: client} do
      held = authorization(client)
      policy = start!(held)

      for override <- [
            [delivery_binding_id: "transport_2"],
            [credential_ref: "cred_2"],
            [organization_id: "org_2"],
            [mission_id: "mission_2"]
          ] do
        assert %{effect: :rejected_mismatch} = install(policy, authorization(client, override))
      end

      assert Authorization.status(policy, Map.new(@address)).held.content_sha256 ==
               held.content_sha256
    end

    test "a mode mismatch verdict ends the listener's readiness", %{client: client} do
      policy = start!(authorization(client))
      assert :ok = Authorization.listener_ready(policy)

      mismatch =
        authorization(client,
          verdict: {:ineligible, :mode_mismatch},
          leaves: [],
          issued_at: DateTime.add(DateTime.utc_now(), 1, :second)
        )

      assert %{effect: :installed} = install(policy, mismatch)
      assert {:error, :mode_mismatch} = Authorization.listener_ready(policy)
      assert {:error, :mode_mismatch} = Authorization.authorize(policy, client.fingerprint)
    end
  end

  defp plaintext_auth do
    Fixtures.authorization(
      organization_id: @org,
      mission_id: @mission,
      delivery_binding_id: @binding,
      credential_ref: nil
    )
  end
end

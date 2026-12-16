# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.ProviderAdapters.InboundDeliveryTLSTest do
  @moduledoc """
  A listening adapter started from an exact authorization, with no management row: the spec says
  who may connect, a push changes it, and the lease fails closed.
  """

  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.Boundary.Ids
  alias Cadence.DataFixtures.ListenerAuthorizations, as: Fixtures
  alias Cadence.MissionRuntime.Engine.{MissionRuntime, ProviderIngressExecutor}
  alias Cadence.MissionRuntime.IngressJournal.FileSystem, as: Journal
  alias Cadence.MissionRuntime.ProviderAdapters

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.{
    ListenerAuthorizationStatus,
    ListenerStarted
  }

  alias Cadence.MissionRuntime.ProviderAdapters.TCPSocket
  alias Cadence.Platform.Secrets.DevelopmentDeliveryTLS
  alias Cadence.SharedListenerFixtures

  @org "org_tls"
  @binding "transport_tls"
  @ref "cred_tls"
  @path "tls-downlink"

  setup do
    material = DevelopmentDeliveryTLS.generate()
    previous = Application.fetch_env(:cadence_platform, :provider_delivery_listener)

    Application.put_env(:cadence_platform, :provider_delivery_listener,
      secret_reference: "test-delivery-server",
      secret_backend: fn %{purpose: "provider_delivery_listener"} ->
        {:ok,
         %{
           material: %{
             certificate_pem: material.server_certificate_pem,
             private_key_pem: material.server_key_pem,
             client_ca_pem: material.client_ca_pem
           }
         }}
      end
    )

    on_exit(fn ->
      case previous do
        {:ok, opts} -> Application.put_env(:cadence_platform, :provider_delivery_listener, opts)
        :error -> Application.delete_env(:cadence_platform, :provider_delivery_listener)
      end
    end)

    %{
      material: material,
      client: Fixtures.client(material),
      other: Fixtures.client(material),
      mission: Ids.new("mission"),
      issued_at: DateTime.utc_now()
    }
  end

  test "the listener authenticates before reading and records the client generation", ctx do
    %{client: client, other: other} = ctx

    listener =
      start_listener!(ctx, authorization(ctx, leaves: [Fixtures.leaf(client, generation: 3)]))

    assert_rejected(connect(listener.port, ctx.material))
    assert_rejected(connect(listener.port, ctx.material, other))
    assert eventually(fn -> reason(listener.adapter) == "unknown_leaf" end)
    assert :empty = Journal.next_entries(listener.journal, :processing, 10, 16_384)

    {:ok, stalled} = :gen_tcp.connect({127, 0, 0, 1}, listener.port, [:binary, active: false])
    {:ok, peer} = connect(listener.port, ctx.material, client)
    :gen_tcp.close(stalled)
    :ok = :ssl.send(peer, SharedListenerFixtures.frame(7))
    assert eventually(fn -> received?(listener.adapter) end)

    assert {:ok, [entry]} = Journal.next_entries(listener.journal, :processing, 10, 16_384)
    fingerprint = client.fingerprint

    assert %{
             "provider_binding_id" => @binding,
             "client_certificate_fingerprint" => ^fingerprint,
             "client_certificate_generation" => 3
           } = entry.metadata.ingress_metadata["delivery_authentication"]
  end

  test "a verified peer of the shared listener hands its first frame and identity to its adapter",
       ctx do
    listener =
      start_listener!(ctx, authorization(ctx, leaves: [Fixtures.leaf(ctx.client)]), shared?: true)

    {:ok, peer} = connect(listener.port, ctx.material, ctx.client)
    :ok = :ssl.send(peer, SharedListenerFixtures.frame(7))
    assert eventually(fn -> received?(listener.adapter) end)

    assert {:ok, [entry]} = Journal.next_entries(listener.journal, :processing, 10, 16_384)

    assert entry.metadata.ingress_metadata["delivery_authentication"][
             "client_certificate_fingerprint"
           ] == ctx.client.fingerprint
  end

  test "a pushed revocation closes the connected peer and refuses it from then on", ctx do
    listener = start_listener!(ctx, authorization(ctx, leaves: [Fixtures.leaf(ctx.client)]))
    {:ok, peer} = connect(listener.port, ctx.material, ctx.client)
    :ok = :ssl.send(peer, SharedListenerFixtures.frame(7))
    assert eventually(fn -> received?(listener.adapter) end)

    revoked =
      authorization(ctx, leaves: [Fixtures.leaf(ctx.client, state: :revoked)], issued_after: 1)

    assert {:ok, %{effect: :installed, listener: :open}} = push(ctx, listener, revoked)

    assert {:error, :closed} = :ssl.recv(peer, 0, 2_000)
    assert eventually(fn -> reason(listener.adapter) == "revoked" end)
    assert_rejected(connect(listener.port, ctx.material, ctx.client))
  end

  test "a late or reordered push cannot grant a revoked fingerprint again", ctx do
    listener = start_listener!(ctx, authorization(ctx, leaves: [Fixtures.leaf(ctx.client)]))

    revoked =
      authorization(ctx, leaves: [Fixtures.leaf(ctx.client, state: :revoked)], issued_after: 5)

    assert {:ok, %{effect: :installed}} = push(ctx, listener, revoked)

    older = authorization(ctx, leaves: [Fixtures.leaf(ctx.client)], issued_after: 1)
    assert {:ok, %{effect: :ignored_older}} = push(ctx, listener, older)

    newer = authorization(ctx, leaves: [Fixtures.leaf(ctx.client)], issued_after: 10)
    assert {:ok, %{effect: :installed}} = push(ctx, listener, newer)

    assert_rejected(connect(listener.port, ctx.material, ctx.client))
    assert eventually(fn -> reason(listener.adapter) == "revoked" end)
  end

  test "a push for another binding is rejected and changes nothing", ctx do
    held = authorization(ctx, leaves: [Fixtures.leaf(ctx.client)])
    listener = start_listener!(ctx, held)

    wrong = authorization(ctx, leaves: [], delivery_binding_id: "other", issued_after: 1)
    assert {:ok, %{effect: :rejected_mismatch}} = push(ctx, listener, wrong)

    assert [%ListenerAuthorizationStatus{held: %{content_sha256: sha}}] =
             ProviderAdapters.listener_authorizations(ctx.mission)

    assert sha == held.content_sha256
    {:ok, peer} = connect(listener.port, ctx.material, ctx.client)
    assert {:ok, _snapshot} = TCPSocket.snapshot(listener.adapter)
    :ssl.close(peer)
  end

  test "a mode mismatch verdict closes the replaced listener", ctx do
    listener = start_listener!(ctx, authorization(ctx, leaves: [Fixtures.leaf(ctx.client)]))
    {:ok, peer} = connect(listener.port, ctx.material, ctx.client)
    :ok = :ssl.send(peer, SharedListenerFixtures.frame(7))
    assert eventually(fn -> received?(listener.adapter) end)

    mismatch =
      authorization(ctx, verdict: {:ineligible, :mode_mismatch}, leaves: [], issued_after: 1)

    assert {:ok, %{effect: :installed, listener: :closed_replaced}} =
             push(ctx, listener, mismatch)

    assert {:error, :closed} = :ssl.recv(peer, 0, 2_000)
    assert eventually(fn -> reason(listener.adapter) == "mode_mismatch" end)

    assert {:error, :econnrefused} =
             :gen_tcp.connect({127, 0, 0, 1}, listener.port, [:binary, active: false])
  end

  test "the index is refused once its lease lapses and accepted again when control renews it",
       ctx do
    held = authorization(ctx, leaves: [Fixtures.leaf(ctx.client)], lease_ms: 300)
    listener = start_listener!(ctx, held)
    {:ok, peer} = connect(listener.port, ctx.material, ctx.client)
    :ssl.close(peer)

    Process.sleep(400)
    assert_rejected(connect(listener.port, ctx.material, ctx.client))
    assert eventually(fn -> reason(listener.adapter) == "stale_index" end)

    renewal = authorization(ctx, leaves: [Fixtures.leaf(ctx.client)], issued_after: 1)
    assert {:ok, %{effect: :renewed}} = push(ctx, listener, renewal)
    assert {:ok, peer} = connect(listener.port, ctx.material, ctx.client)
    :ssl.close(peer)
  end

  test "an adapter restarted with a lapsed authorization waits for control", ctx do
    lapsed =
      authorization(ctx,
        leaves: [Fixtures.leaf(ctx.client)],
        issued_at: DateTime.add(DateTime.utc_now(), -120, :second)
      )

    listener = start_listener!(ctx, lapsed)
    assert_rejected(connect(listener.port, ctx.material, ctx.client))
    assert eventually(fn -> reason(listener.adapter) == "stale_index" end)

    fresh = authorization(ctx, leaves: [Fixtures.leaf(ctx.client)])
    assert {:ok, %{effect: :installed}} = push(ctx, listener, fresh)
    assert {:ok, _peer} = connect(listener.port, ctx.material, ctx.client)
  end

  test "an adapter that is not running answers the push with an error", ctx do
    update =
      Fixtures.update(authorization(ctx, leaves: []),
        realized_contact_id: "contact_missing",
        path_id: @path,
        provider_binding_id: "missing"
      )

    assert {:error, {:provider_runtime_not_running, "missing"}} =
             ProviderAdapters.update_listener_authorization(
               ctx.mission,
               "contact_missing",
               @path,
               "missing",
               :tcp_socket,
               update
             )

    assert [] = ProviderAdapters.listener_authorizations(ctx.mission)
  end

  test "a managed listener without an authorization does not start", ctx do
    assert {:error, _reason} = start_listener(ctx, nil)
  end

  defp authorization(ctx, opts) do
    {after_seconds, opts} = Keyword.pop(opts, :issued_after, 0)

    Fixtures.authorization(
      Keyword.merge(
        [
          organization_id: @org,
          mission_id: ctx.mission,
          delivery_binding_id: @binding,
          credential_ref: @ref,
          issued_at: DateTime.add(ctx.issued_at, after_seconds, :second)
        ],
        opts
      )
    )
  end

  defp push(ctx, listener, authorization) do
    ProviderAdapters.update_listener_authorization(
      ctx.mission,
      listener.contact_id,
      @path,
      listener.id,
      :tcp_socket,
      Fixtures.update(authorization,
        realized_contact_id: listener.contact_id,
        path_id: @path,
        provider_binding_id: listener.id
      )
    )
  end

  test "a listener announces itself when it starts and again when its supervisor restarts it",
       ctx do
    :ok = ListenerStarted.subscribe(ctx.mission, relay(self()))
    held = authorization(ctx, leaves: [Fixtures.leaf(ctx.client)])
    listener = start_listener!(ctx, held)
    id = listener.id
    contact_id = listener.contact_id

    assert_receive {:listener_started,
                    %ListenerStarted{
                      mission_id: mission,
                      status: %ListenerAuthorizationStatus{
                        provider_binding_id: ^id,
                        realized_contact_id: ^contact_id,
                        path_id: @path,
                        adapter_key: :tcp_socket,
                        binding: %{delivery_binding_id: @binding},
                        held: %{content_sha256: sha}
                      }
                    }},
                   1_000

    assert mission == ctx.mission
    assert sha == held.content_sha256

    ref = Process.monitor(listener.adapter)
    Process.exit(listener.adapter, :kill)
    assert_receive {:DOWN, ^ref, :process, _pid, :killed}, 1_000

    assert_receive {:listener_started,
                    %ListenerStarted{
                      status: %ListenerAuthorizationStatus{provider_binding_id: ^id}
                    }},
                   2_000
  end

  test "a listener restarted with a lapsed authorization announces that it holds none", ctx do
    :ok = ListenerStarted.subscribe(ctx.mission, relay(self()))
    lapsed = authorization(ctx, leaves: [Fixtures.leaf(ctx.client)], issued_after: -120)
    _listener = start_listener!(ctx, lapsed)

    assert_receive {:listener_started, %ListenerStarted{status: %{held: nil}}}, 1_000
  end

  # The event bus delivers by call in tests: answer it, then hand the fact to the test.
  defp relay(test) do
    pid = spawn_link(fn -> relay_loop(test) end)
    on_exit(fn -> Process.exit(pid, :kill) end)
    pid
  end

  defp relay_loop(test) do
    receive do
      {:"$gen_call", from, {:cadence_fact, _topic, fact}} ->
        GenServer.reply(from, :ok)
        send(test, {:listener_started, fact})
    end

    relay_loop(test)
  end

  defp start_listener!(ctx, authorization, opts \\ []) do
    {:ok, listener} = start_listener(ctx, authorization, opts)
    listener
  end

  defp start_listener(ctx, authorization, opts \\ []) do
    id = Ids.new("provider_profile")
    contact_id = Ids.new("contact")
    port = SharedListenerFixtures.free_port()

    configuration = %{
      "mode" => "listen",
      "host" => "127.0.0.1",
      "port" => port,
      "delivery_auth" => "mtls",
      "delivery_credential_ref" => @ref,
      "ingress_protocol_family" => :tm,
      "fixed_message_bytes" => 10,
      "listener" => if(opts[:shared?], do: "shared", else: "own")
    }

    metadata = %{
      "transport_origin" => "provider_managed",
      "mission_provider_id" => "provider_tls",
      "materialized_from_transport_id" => @binding
    }

    base = [
      organization_id: @org,
      mission_id: ctx.mission,
      realized_contact_id: contact_id,
      path_id: @path,
      provider_binding_id: id
    ]

    journal = start_supervised!({Journal, base}, id: {:ingress_journal, contact_id})

    executor =
      start_supervised!(
        {ProviderIngressExecutor, [persistence_projector_name: :unused] ++ base},
        id: {:provider_ingress_executor, contact_id}
      )

    child =
      {TCPSocket,
       [
         name: MissionRuntime.provider_runtime_name(ctx.mission, contact_id, @path, id),
         configuration: configuration,
         provider_binding_metadata: metadata,
         listener_authorization: authorization,
         source_endpoint_spacecraft_scid: 7,
         direction: :downlink,
         ingress_journal_name: journal,
         ingress_executor_name: executor
       ] ++ base}

    case start_supervised(child, id: {:tcp_socket_provider, contact_id}) do
      {:ok, adapter} ->
        {:ok, snapshot} = TCPSocket.snapshot(adapter)

        {:ok,
         %{
           adapter: adapter,
           journal: journal,
           port: snapshot.port,
           id: id,
           contact_id: contact_id
         }}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp connect(port, material, client \\ nil) do
    opts = [:binary, active: false, verify: :verify_peer, cacerts: [der(material.server_ca_pem)]]
    opts = if client, do: opts ++ [cert: client.certificate, key: client.key], else: opts
    :ssl.connect({127, 0, 0, 1}, port, opts, 2_000)
  end

  defp der(pem) do
    [{:Certificate, certificate, :not_encrypted}] = :public_key.pem_decode(pem)
    certificate
  end

  defp assert_rejected({:error, _reason}), do: :ok

  defp assert_rejected({:ok, peer}) do
    assert {:error, _reason} = :ssl.recv(peer, 0, 2_000)
  end

  defp received?(adapter) do
    {:ok, snapshot} = TCPSocket.snapshot(adapter)
    snapshot.downlink_bytes_received > 0
  end

  defp reason(adapter) do
    case TCPSocket.refusals(adapter) do
      {:ok, %{refusals: %{last: %{reason: reason}}}} -> reason
      _status -> nil
    end
  end

  defp eventually(fun, attempts \\ 50)
  defp eventually(fun, 0), do: fun.()

  defp eventually(fun, attempts) do
    if fun.() do
      true
    else
      Process.sleep(20)
      eventually(fun, attempts - 1)
    end
  end
end

defmodule CadenceSimulator.COP1.LoopbackIntegrationTest do
  use CadenceSimulator.DataCase, async: false

  @moduletag :integration

  alias Cadence.Control.Commanding.Release
  alias Cadence.TestSupport.MissionModelBuilders

  alias Cadence.Control.Commanding
  alias Cadence.Control.Execution
  alias Cadence.Control.Schedule
  alias Cadence.Management.Catalog
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.MissionRuntime.Engine
  alias Cadence.Platform.Jobs
  alias Cadence.Platform.Jobs.Runner, as: JobRunner

  alias Cadence.Control.Schedule.Contracts.RealizedContact
  alias Cadence.Management.Catalog.Contracts.Artifact
  alias Cadence.Management.Commanding.Contracts.CommandRequest
  alias Cadence.Management.Contacts.Contracts.{Path, ProviderBinding, TransportBinding}
  alias Cadence.Management.SourceEndpoints.Contracts.SourceEndpoint
  alias Cadence.Management.Spacecraft
  alias Cadence.RootComposition
  alias Cadence.SessionTestSupport
  alias CadenceSimulator.COP1.LoopbackPeer

  @organization_id "org-sim-cop1"
  @mission_id "mission-sim-cop1"
  @spacecraft_id "sc-sim-cop1"
  # The release guard (#38) requires the gateway binding and the spacecraft to share a SCID.
  @scid 31
  @source_endpoint_id "source-endpoint-sim-cop1"

  setup do
    persist_mission_scope(@organization_id, @mission_id)
    source_endpoint = persist_source_endpoint()
    command_model = import_command_model()
    {:ok, source_endpoint: source_endpoint, command_model: command_model}
  end

  test "loopback peer satisfies cop1 completion through the tcp provider", c do
    snapshot = loopback_round_trip(c, %{}, [])
    assert snapshot.tc_frame_count == 1 and snapshot.clcw_count == 2
  end

  test "#59: a pass's FOP takes V(S) from the FARM's first report (V(R) = 7), not 0", c do
    snapshot =
      loopback_round_trip(c, %{"cop1_initialization" => "first_clcw"}, farm_initial_vr: 7)

    # The command's frame carried sequence number 7, and the FARM accepted it.
    assert snapshot.last_tc_frame_seq == 7
    assert snapshot.last_clcw_report_value == 8
  end

  defp loopback_round_trip(
         %{source_endpoint: source_endpoint, command_model: command_model},
         gateway_extra,
         peer_extra
       ) do
    SessionTestSupport.install_default_policy!()

    provider_binding =
      ProviderBinding.new(%{
        provider_binding_id: "tcp-uplink-provider-alpha",
        adapter_key: :tcp_socket,
        configuration: %{
          uplink_resource_id: "test-loopback-session",
          mode: :listen,
          expected_peer_addresses: ["127.0.0.1/32", "::1/128"],
          port: 0,
          ingress_protocol_family: :cop1_clcw,
          fixed_message_bytes: 4,
          ingress_transport_binding_id: "uplink-gateway-alpha"
        }
      })

    realized_contact =
      persist_active_uplink_contact(
        source_endpoint.source_endpoint_id,
        Map.merge(
          %{
            "service_name" => "cop1",
            "scid" => @scid,
            "cop1_mode" => "fop",
            "cop1_timeout_ms" => 500,
            "cop1_max_retransmit" => 2,
            "provider_binding_id" => provider_binding.provider_binding_id,
            "provider_adapter_key" => "tcp_socket"
          },
          gateway_extra
        ),
        [provider_binding]
      )

    assert {:ok, path_snapshot} =
             Engine.path_runtime_snapshot(
               @mission_id,
               realized_contact.realized_contact_id,
               "uplink-path-alpha"
             )

    [provider_runtime_snapshot] = path_snapshot.provider_runtimes

    {:ok, loopback_peer} =
      CadenceSimulator.start_cop1_loopback_peer(
        [host: "127.0.0.1", port: provider_runtime_snapshot.port, tc_frame_size: 32] ++
          peer_extra
      )

    on_exit(fn ->
      if Process.alive?(loopback_peer), do: CadenceSimulator.stop_simulator(loopback_peer)
    end)

    assert_eventually(fn -> LoopbackPeer.snapshot(loopback_peer).connected? end)

    # The peer's connect returns before the listening provider has accepted it, and the session
    # review behind ready!/4 refuses until it has (:tcp_provider_not_connected).
    assert_eventually(fn ->
      match?(
        {:ok, %{provider_runtimes: [%{connected?: true}]}},
        Engine.path_runtime_snapshot(
          @mission_id,
          realized_contact.realized_contact_id,
          "uplink-path-alpha"
        )
      )
    end)

    SessionTestSupport.ready!(
      @mission_id,
      realized_contact.realized_contact_id,
      "uplink-path-alpha",
      "uplink-gateway-alpha"
    )

    command_request =
      CommandRequest.new(%{
        mission_id: @mission_id,
        source_endpoint_ref: source_endpoint.source_endpoint_id,
        mission_model_revision_id: command_model.revision_id,
        command_id: MissionModelBuilders.command_id!(command_model, "TRANSMIT_BURST"),
        requested_by: %{"user_id" => "requester-loopback"}
      })

    assert {:ok, persisted_request} =
             Cadence.CommandMemberFixtures.persist(@organization_id, command_request)

    assert {:ok, %{queue_entry: queue_entry}} =
             Cadence.CommandMemberFixtures.enqueue_and_kick(
               @organization_id,
               @mission_id,
               persisted_request.command_request_id,
               %{"user_id" => "queue-loopback"},
               admin_mode: false
             )

    assert {:ok, %{release_attempt: release_attempt, command_request: released_request}} =
             Release.release_command_queue_entry(
               @organization_id,
               @mission_id,
               queue_entry.command_queue_entry_id,
               realized_contact.realized_contact_id,
               %{"user_id" => "release-loopback"}
             )

    assert released_request.verification_state in [:pending, :satisfied]
    assert release_attempt.verification_state in [:pending, :satisfied]

    assert_eventually(fn ->
      case Commanding.fetch_command_request(
             @organization_id,
             @mission_id,
             released_request.command_request_id
           ) do
        {:ok, request} -> request.verification_state == :satisfied
        _other -> false
      end
    end)

    assert_eventually(fn ->
      case Commanding.fetch_command_release_attempt(
             @organization_id,
             @mission_id,
             release_attempt.command_release_attempt_id
           ) do
        {:ok, attempt} -> attempt.verification_state == :satisfied
        _other -> false
      end
    end)

    assert_eventually(fn ->
      snapshot = LoopbackPeer.snapshot(loopback_peer)
      snapshot.tc_frame_count == 1 and is_integer(snapshot.last_tc_frame_seq)
    end)

    LoopbackPeer.snapshot(loopback_peer)
  end

  defp persist_source_endpoint do
    spacecraft =
      Spacecraft.new(%{
        spacecraft_id: @spacecraft_id,
        mission_id: @mission_id,
        display_name: "SC Simulator",
        scid: @scid
      })

    assert {:ok, _spacecraft} =
             SpacecraftStore.persist_spacecraft(@organization_id, spacecraft)

    source_endpoint =
      SourceEndpoint.new(%{
        source_endpoint_id: @source_endpoint_id,
        mission_id: @mission_id,
        spacecraft_id: @spacecraft_id,
        source_ref: "SC-SIM",
        display_name: "SC Simulator Endpoint"
      })

    assert {:ok, persisted_source_endpoint} =
             Cadence.SourceEndpointFixtures.persist(@organization_id, source_endpoint)

    persisted_source_endpoint
  end

  defp import_command_model do
    artifact =
      Artifact.new(%{
        artifact_id: "artifact-simulator-loopback-commanding",
        organization_id: @organization_id,
        mission_id: @mission_id,
        catalog_family: :combined,
        artifact_name: "simulator-commanding-dev.yaml",
        format_key: "cadence_yaml",
        media_type: "application/yaml",
        source_artifact: """
        version: "1.0.0"

        commands:
          - name: TRANSMIT_BURST
            opcode: 0x02
            parameters: []
            verifiers:
              - name: Uplink Started
                phase: start
                timeout_ms: 5000
                success_criteria:
                  criteria_type: comparison
                  subject_ref: transport:started
                  comparison: equal
                  value: true
              - name: Uplink Completed
                phase: completion
                timeout_ms: 5000
                success_criteria:
                  criteria_type: comparison
                  subject_ref: transport:completed
                  comparison: equal
                  value: true
        """,
        uploaded_by: %{"service_identity_id" => "svc-simulator-loopback"}
      })

    assert {:ok, persisted_artifact} =
             Catalog.persist_artifact(@organization_id, artifact)

    assert {:ok, queued_run} =
             Catalog.start_import_run(
               @organization_id,
               @mission_id,
               persisted_artifact.artifact_id,
               "cadence_yaml",
               requested_by: %{"service_identity_id" => "svc-simulator-loopback"}
             )

    assert {:ok, queued_job} =
             Jobs.fetch_job_for_run(:catalog_import_run, queued_run.import_run_id)

    assert [claimed_job] = Jobs.claim_jobs(1)
    assert claimed_job.job_id == queued_job.job_id

    assert {:ok, completed_job} =
             JobRunner.run_job(RootComposition.job_runner(), queued_job.job_id)

    assert completed_job.status == :completed

    assert {:ok, completed_run} =
             Catalog.fetch_import_run(
               @organization_id,
               @mission_id,
               queued_run.import_run_id
             )

    Cadence.MissionModelFixtures.activate_imported_model!(
      @organization_id,
      @mission_id,
      completed_run.result_document
    )
  end

  defp persist_active_uplink_contact(
         source_endpoint_ref,
         transport_configuration,
         provider_bindings
       ) do
    realized_contact =
      RealizedContact.new(%{
        realized_contact_id:
          "realized-contact-uplink-" <> Integer.to_string(System.unique_integer([:positive])),
        organization_id: @organization_id,
        mission_id: @mission_id,
        source_endpoint_refs: [source_endpoint_ref],
        clock_mode: :live,
        initial_time: DateTime.utc_now(),
        paths: [
          Path.new(%{
            path_id: "uplink-path-alpha",
            direction: :uplink,
            selection_role: :selected,
            source_endpoint_ref: source_endpoint_ref,
            provider_bindings: provider_bindings,
            transport_bindings: [
              TransportBinding.new(%{
                transport_binding_id: "uplink-gateway-alpha",
                family_key: :uplink_gateway,
                target_scope: :path,
                # #38: a release gateway names its spacecraft (SC Simulator's SCID).
                configuration: Map.put_new(transport_configuration, "scid", 0)
              })
            ]
          })
        ]
      })

    assert {:ok, _persisted_realized_contact} =
             Schedule.persist_realized_contact(@organization_id, realized_contact)

    assert {:ok, _pid} =
             Execution.start_realized_contact(
               @organization_id,
               @mission_id,
               realized_contact.realized_contact_id
             )

    realized_contact
  end

  # Up to 15 s, polling every 50 ms: a real TCP round trip and COP-1 verification can take longer
  # than 1 s on a busy machine, and one runtime snapshot call can itself wait out its 5 s call
  # timeout under CI load (#334). A call that times out means "not yet", not a failed test; a
  # provider that died still fails here, when the deadline passes.
  defp assert_eventually(fun) when is_function(fun, 0) do
    poll_until(fun, System.monotonic_time(:millisecond) + 15_000)
  end

  defp poll_until(fun, deadline) do
    cond do
      holds?(fun) ->
        :ok

      System.monotonic_time(:millisecond) >= deadline ->
        flunk("condition was not satisfied in time")

      true ->
        Process.sleep(50)
        poll_until(fun, deadline)
    end
  end

  defp holds?(fun) do
    fun.()
  catch
    :exit, {:timeout, {GenServer, :call, _args}} -> false
  end
end

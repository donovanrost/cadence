# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.Engine.TCPSocketProviderTest do
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  import Ecto.Query
  import ExUnit.CaptureLog

  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet}
  alias Cadence.Contacts.Execution
  alias Cadence.Contacts.Schedule
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.SourceEndpoints.Contracts.SourceEndpoint
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.GroundNetwork.GroundStations.Contracts.GroundStation
  alias Cadence.GroundNetwork.GroundStations.GroundStationStore
  alias Cadence.GroundNetwork.LinkProfiles.Contracts.{Path, ProviderBinding}
  alias Cadence.MissionRuntime.Engine
  alias Cadence.MissionRuntime.Engine.MissionRuntime
  alias Cadence.MissionRuntime.IngressArchive.Postgres.RawEvidenceRow
  alias Cadence.MissionRuntime.Protocol.RecordArchive.Postgres.ProtocolAnomalyRow
  alias Cadence.MissionRuntime.Protocol.RecordArchive.Postgres.TransferFrameRecordRow
  alias Cadence.MissionRuntime.ProviderAdapters.TCPSocket.ConnectionStateWriter
  alias Cadence.Telemetry.Storage.SampleRecords.TelemetrySampleRow

  alias Cadence.MissionRuntime.ProviderAdapters.TCPSocket.Instrumentation,
    as: TCPSocketInstrumentation

  alias Cadence.Platform.ObservableIntervals
  alias Cadence.Telemetry.PacketDefinition
  alias CCSDS.Core.SDUOctets
  alias CCSDS.SDLP.TM.Segmentation

  test "tcp provider ingests fixed-size TM frames into the active mission runtime" do
    handler_id = "tcp-receive-test-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler_id,
        TCPSocketInstrumentation.receive_event(),
        fn event, measurements, metadata, test_pid ->
          send(test_pid, {:tcp_receive_event, event, measurements, metadata})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    organization_id = unique_id("org-tcp-provider")
    fixture_id = Integer.to_string(System.unique_integer([:positive]))
    mission_id = "mission-tcp-provider-" <> fixture_id

    persist_mission_scope(organization_id, mission_id)

    spacecraft =
      Spacecraft.new(%{
        spacecraft_id: "sc-tcp-provider-" <> fixture_id,
        mission_id: mission_id,
        display_name: "SC TCP"
      })

    assert {:ok, _spacecraft} =
             SpacecraftStore.persist_spacecraft(organization_id, spacecraft)

    source_endpoint =
      SourceEndpoint.new(%{
        source_endpoint_id: "endpoint-tcp-provider-" <> fixture_id,
        mission_id: mission_id,
        spacecraft_id: spacecraft.spacecraft_id,
        source_ref: "provider/tcp"
      })

    assert {:ok, persisted_source_endpoint} =
             Cadence.SourceEndpointFixtures.persist(organization_id, source_endpoint)

    packet_definition =
      PacketDefinition.new(%{
        mission_id: mission_id,
        packet_definition_id: "packet-tcp-provider-" <> fixture_id,
        packet_name: "TMHK",
        apid: 42,
        version: 1,
        fields: [
          %{field_id: "counter", name: "counter", offset_bits: 0, size_bits: 16, data_type: :uint}
        ]
      })

    binding_set =
      BindingSet.new(%{
        mission_id: mission_id,
        binding_set_id: "tcp-provider-basis-" <> fixture_id,
        version: 1,
        rules: [
          BindingRule.new(%{
            binding_rule_id: "tcp-provider-telemetry-rule-" <> fixture_id,
            handler_key: :definition_bound_telemetry,
            packet_kind: :space_packet,
            apid: 42,
            priority: 10,
            handler_configuration: packet_definition
          })
        ]
      })

    assert {:ok, persisted_binding_set} =
             Governance.persist_binding_set(organization_id, binding_set)

    assert {:ok, _activation} =
             Cadence.ActivationFixtures.activate_binding_set(
               organization_id,
               mission_id,
               persisted_binding_set.binding_set_id,
               persisted_binding_set.version,
               activated_by: %{"service_identity_id" => "svc-test"}
             )

    frame_size = 10
    downlink_path_id = "tcp-downlink-path-" <> fixture_id
    provider_binding_id = "tcp-downlink-provider-" <> fixture_id
    transport_id = "tcp-transport-" <> fixture_id

    {:ok, station} =
      GroundStationStore.persist_ground_station(
        organization_id,
        GroundStation.new(%{
          mission_id: mission_id,
          ground_station_id: "tcp-station-" <> fixture_id,
          display_name: "TCP test station",
          metadata: %{"provider_station_ref" => "provider-station"}
        })
      )

    realized_contact =
      RealizedContact.new(%{
        realized_contact_id: "tcp-provider-contact-" <> fixture_id,
        organization_id: organization_id,
        mission_id: mission_id,
        source_endpoint_refs: [persisted_source_endpoint.source_endpoint_id],
        clock_mode: :live,
        initial_time: DateTime.utc_now(),
        metadata: %{"ground_station_ref" => "provider-station"},
        paths: [
          Path.new(%{
            path_id: "tcp-uplink-path-" <> fixture_id,
            direction: :uplink,
            selection_role: :selected,
            source_endpoint_ref: persisted_source_endpoint.source_endpoint_id
          }),
          Path.new(%{
            path_id: downlink_path_id,
            direction: :downlink,
            selection_role: :selected,
            source_endpoint_ref: persisted_source_endpoint.source_endpoint_id,
            provider_bindings: [
              ProviderBinding.new(%{
                provider_binding_id: provider_binding_id,
                adapter_key: :tcp_socket,
                metadata: %{"materialized_from_transport_id" => transport_id},
                configuration: %{
                  mode: :listen,
                  expected_peer_addresses: ["127.0.0.1/32", "::1/128"],
                  port: 0,
                  quiet_connection_ms: 60_000,
                  ingress_protocol_family: :tm,
                  frame_size: frame_size,
                  ingress_metadata: %{
                    frame_size: frame_size,
                    ocf_length: 0
                  }
                }
              })
            ]
          })
        ]
      })

    assert {:ok, _persisted_realized_contact} =
             Schedule.persist_realized_contact(organization_id, realized_contact)

    [frame_one, frame_two] = build_tm_space_packet_frames(42, 4, <<0, 21>>, frame_size)
    captured_bytes = byte_size(frame_one <> frame_two)

    assert {:ok, _pid} =
             Execution.start_realized_contact(
               organization_id,
               mission_id,
               realized_contact.realized_contact_id
             )

    assert_eventually(fn ->
      length(connection_intervals(organization_id, mission_id, transport_id)) == 1
    end)

    socket =
      with_connection_writer_suspended(fn ->
        snapshot = fn ->
          assert {:ok, path} =
                   Engine.path_runtime_snapshot(
                     mission_id,
                     realized_contact.realized_contact_id,
                     downlink_path_id
                   )

          assert [provider] = path.provider_runtimes
          provider
        end

        provider = snapshot.()
        assert is_integer(provider.port) and provider.port > 0
        assert provider.source_endpoint_spacecraft_id == spacecraft.spacecraft_id
        assert provider.ingress_executor.queue_depth == 0
        assert provider.ingress_executor.failed_count == 0
        assert provider.ingress_persistence_projector.queue_depth == 0
        assert provider.ingress_persistence_projector.failed_count == 0

        {:ok, socket} =
          :gen_tcp.connect(~c"127.0.0.1", provider.port, [:binary, packet: 0, active: false])

        on_exit(fn -> :gen_tcp.close(socket) end)

        assert :ok = :gen_tcp.send(socket, frame_one <> frame_two)
        assert_eventually(fn -> snapshot.().ingress_journal.next_offset == captured_bytes end)

        assert [pending] = connection_intervals(organization_id, mission_id, transport_id)
        assert pending.payload["connection_state"] == "connecting"

        socket
      end)

    assert_eventually(fn ->
      count_for_mission(TelemetrySampleRow, :sample_id, mission_id) == 1
    end)

    assert count_for_mission(TransferFrameRecordRow, :frame_record_id, mission_id) == 2

    assert_eventually(fn ->
      length(connection_intervals(organization_id, mission_id, transport_id)) == 2
    end)

    assert [connecting, connected] =
             connection_intervals(organization_id, mission_id, transport_id)

    assert connecting.payload["connection_state"] == "connecting"
    assert connected.payload["connection_state"] == "connected"
    assert connecting.ends_at == connected.starts_at
    assert connected.ends_at == nil
    assert connected.payload["realized_contact_id"] == realized_contact.realized_contact_id
    assert connected.payload["ground_station_id"] == station.ground_station_id

    first_frame_rows =
      TransferFrameRecordRow
      |> where([row], row.mission_id == ^mission_id)
      |> order_by([row], asc: row.raw_frame_offset_bytes)
      |> select([row], {row.frame_record_id, row.raw_frame_offset_bytes})
      |> Repo.all()

    assert [{"frame_" <> _, 0}, {"frame_" <> _, 10}] = first_frame_rows

    receive_events = assert_receive_bytes(byte_size(frame_one <> frame_two))

    assert Enum.all?(receive_events, fn {_measurements, metadata} ->
             metadata == %{direction: :downlink, protocol_family: :tm}
           end)

    assert Enum.all?(receive_events, fn {measurements, _metadata} ->
             measurements.byte_count > 0 and measurements.duration_us >= 0
           end)

    assert_eventually(fn ->
      {:ok, snapshot} =
        Engine.path_runtime_snapshot(
          mission_id,
          realized_contact.realized_contact_id,
          downlink_path_id
        )

      [provider] = snapshot.provider_runtimes
      provider.ingress_journal.cursors == %{processing: captured_bytes, archive: captured_bytes}
    end)

    assert {:ok, refreshed_snapshot} =
             Engine.path_runtime_snapshot(
               mission_id,
               realized_contact.realized_contact_id,
               downlink_path_id
             )

    [refreshed_provider_runtime_snapshot] = refreshed_snapshot.provider_runtimes
    captured_entry_count = refreshed_provider_runtime_snapshot.ingress_journal.appended_entries

    semantic_batch_count =
      refreshed_provider_runtime_snapshot.ingress_journal_consumer.acknowledged_batches

    assert count_for_mission(RawEvidenceRow, :evidence_id, mission_id) == semantic_batch_count

    assert refreshed_provider_runtime_snapshot.ingress_executor.processed_count ==
             semantic_batch_count

    assert refreshed_provider_runtime_snapshot.ingress_executor.failed_count == 0

    assert refreshed_provider_runtime_snapshot.ingress_persistence_projector.persisted_count ==
             semantic_batch_count

    assert refreshed_provider_runtime_snapshot.ingress_persistence_projector.failed_count == 0
    assert refreshed_provider_runtime_snapshot.tcp_read_count >= 1
    assert refreshed_provider_runtime_snapshot.avg_tcp_read_bytes > 0.0

    assert refreshed_provider_runtime_snapshot.ingress_journal.next_offset == captured_bytes

    assert refreshed_provider_runtime_snapshot.ingress_journal.cursors.processing ==
             captured_bytes

    assert refreshed_provider_runtime_snapshot.ingress_journal.cursors.archive == captured_bytes

    assert refreshed_provider_runtime_snapshot.ingress_journal_consumer.acknowledged_entries ==
             captured_entry_count

    assert refreshed_provider_runtime_snapshot.ingress_archive_consumer.archived_entries ==
             captured_entry_count

    assert refreshed_provider_runtime_snapshot.ingress_archive_consumer.archived_bytes ==
             captured_bytes

    assert refreshed_provider_runtime_snapshot.ingress_archive_consumer.failed_count == 0

    sample_row =
      TelemetrySampleRow
      |> where([row], row.mission_id == ^mission_id and row.point_name == "TMHK.counter")
      |> Repo.one!()

    assert sample_row.raw_value == %{"value" => 21}

    append_handler_id = "tcp-accepted-ingress-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        append_handler_id,
        [:cadence, :ingress_journal, :append],
        fn event, measurements, metadata, test_pid ->
          send(test_pid, {:ingress_journal_append, event, measurements, metadata})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(append_handler_id) end)

    blocked_read_handler_id = "tcp-drain-in-flight-read-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        blocked_read_handler_id,
        TCPSocketInstrumentation.receive_event(),
        fn _event, _measurements, _metadata, test_pid ->
          send(test_pid, {:read_before_append, self()})

          receive do
            :finish_read -> :ok
          after
            5_000 -> raise "Test did not release the pending read"
          end
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(blocked_read_handler_id) end)

    [frame_three, frame_four] = build_tm_space_packet_frames(42, 5, <<0, 22>>, frame_size)
    assert :ok = :gen_tcp.send(socket, frame_three <> frame_four)
    assert_receive {:read_before_append, receiver}
    drain = Task.async(fn -> Engine.drain() end)
    assert {:error, :closed} = :gen_tcp.recv(socket, 0, 1_000)
    send(receiver, :finish_read)

    assert_receive {:ingress_journal_append, [:cadence, :ingress_journal, :append],
                    %{bytes: accepted_bytes}, %{provider_binding_id: ^provider_binding_id}},
                   1_000

    assert accepted_bytes == byte_size(frame_three <> frame_four)

    assert {:ok, %{contacts: 1, journals: [journal]}} = Task.await(drain)
    assert journal.tail == captured_bytes + accepted_bytes
    assert journal.cursors == %{processing: journal.tail, archive: journal.tail}
    assert Engine.running_mission_ids() == []

    assert [_, closed_connected, disconnected] =
             connection_intervals(organization_id, mission_id, transport_id)

    assert closed_connected.interval_id == connected.interval_id
    assert closed_connected.ends_at == disconnected.starts_at
    assert disconnected.payload["connection_state"] == "disconnected"
    assert disconnected.subject_id == transport_id

    checkpoint =
      refreshed_provider_runtime_snapshot.ingress_journal.stream_path
      |> Elixir.Path.join("cursors.term")
      |> File.read!()
      |> :erlang.binary_to_term([:safe])

    assert checkpoint.cursors == journal.cursors

    refute Engine.realized_contact_running?(
             mission_id,
             realized_contact.realized_contact_id
           )

    assert count_for_mission(TelemetrySampleRow, :sample_id, mission_id) == 2

    assert TransferFrameRecordRow
           |> where([row], row.mission_id == ^mission_id)
           |> order_by([row], asc: row.raw_frame_offset_bytes)
           |> select([row], row.raw_frame_offset_bytes)
           |> Repo.all() == [0, 10, 20, 30]
  end

  test "tcp provider listen mode recovers when the socket receiver exits unexpectedly" do
    organization_id = unique_id("org-tcp-provider")
    fixture_id = Integer.to_string(System.unique_integer([:positive]))
    mission_id = "mission-tcp-provider-" <> fixture_id

    persist_mission_scope(organization_id, mission_id)

    spacecraft =
      Spacecraft.new(%{
        spacecraft_id: "sc-tcp-provider-" <> fixture_id,
        mission_id: mission_id,
        display_name: "SC TCP"
      })

    assert {:ok, _spacecraft} =
             SpacecraftStore.persist_spacecraft(organization_id, spacecraft)

    source_endpoint =
      SourceEndpoint.new(%{
        source_endpoint_id: "endpoint-tcp-provider-" <> fixture_id,
        mission_id: mission_id,
        spacecraft_id: spacecraft.spacecraft_id,
        source_ref: "provider/tcp"
      })

    assert {:ok, persisted_source_endpoint} =
             Cadence.SourceEndpointFixtures.persist(organization_id, source_endpoint)

    packet_definition =
      PacketDefinition.new(%{
        mission_id: mission_id,
        packet_definition_id: "packet-tcp-provider-" <> fixture_id,
        packet_name: "TMHK",
        apid: 42,
        version: 1,
        fields: [
          %{field_id: "counter", name: "counter", offset_bits: 0, size_bits: 16, data_type: :uint}
        ]
      })

    binding_set =
      BindingSet.new(%{
        mission_id: mission_id,
        binding_set_id: "tcp-provider-basis-" <> fixture_id,
        version: 1,
        rules: [
          BindingRule.new(%{
            binding_rule_id: "tcp-provider-telemetry-rule-" <> fixture_id,
            handler_key: :definition_bound_telemetry,
            packet_kind: :space_packet,
            apid: 42,
            priority: 10,
            handler_configuration: packet_definition
          })
        ]
      })

    assert {:ok, persisted_binding_set} =
             Governance.persist_binding_set(organization_id, binding_set)

    assert {:ok, _activation} =
             Cadence.ActivationFixtures.activate_binding_set(
               organization_id,
               mission_id,
               persisted_binding_set.binding_set_id,
               persisted_binding_set.version,
               activated_by: %{"service_identity_id" => "svc-test"}
             )

    frame_size = 10
    path_id = "tcp-downlink-path-" <> fixture_id
    provider_binding_id = "tcp-downlink-provider-" <> fixture_id

    realized_contact =
      RealizedContact.new(%{
        realized_contact_id: "tcp-provider-contact-" <> fixture_id,
        organization_id: organization_id,
        mission_id: mission_id,
        source_endpoint_refs: [persisted_source_endpoint.source_endpoint_id],
        clock_mode: :live,
        initial_time: DateTime.utc_now(),
        paths: [
          Path.new(%{
            path_id: "tcp-uplink-path-" <> fixture_id,
            direction: :uplink,
            selection_role: :selected,
            source_endpoint_ref: persisted_source_endpoint.source_endpoint_id
          }),
          Path.new(%{
            path_id: path_id,
            direction: :downlink,
            selection_role: :selected,
            source_endpoint_ref: persisted_source_endpoint.source_endpoint_id,
            provider_bindings: [
              ProviderBinding.new(%{
                provider_binding_id: provider_binding_id,
                adapter_key: :tcp_socket,
                configuration: %{
                  mode: :listen,
                  expected_peer_addresses: ["127.0.0.1/32", "::1/128"],
                  port: 0,
                  ingress_protocol_family: :tm,
                  frame_size: frame_size,
                  ingress_metadata: %{
                    frame_size: frame_size,
                    ocf_length: 0
                  }
                }
              })
            ]
          })
        ]
      })

    assert {:ok, _persisted_realized_contact} =
             Schedule.persist_realized_contact(organization_id, realized_contact)

    assert {:ok, _pid} =
             Execution.start_realized_contact(
               organization_id,
               mission_id,
               realized_contact.realized_contact_id
             )

    assert {:ok, path_snapshot} =
             Engine.path_runtime_snapshot(
               mission_id,
               realized_contact.realized_contact_id,
               path_id
             )

    [provider_runtime_snapshot] = path_snapshot.provider_runtimes
    port = provider_runtime_snapshot.port
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, packet: 0, active: false])

    on_exit(fn ->
      :gen_tcp.close(socket)
    end)

    provider_name =
      MissionRuntime.provider_runtime_name(
        mission_id,
        realized_contact.realized_contact_id,
        path_id,
        provider_binding_id
      )

    assert_eventually(fn ->
      provider_name
      |> :sys.get_state()
      |> Map.fetch!(:socket_receiver_pid)
      |> is_pid()
    end)

    receiver_pid = provider_name |> :sys.get_state() |> Map.fetch!(:socket_receiver_pid)
    assert is_pid(receiver_pid)

    [frame_one, frame_two] = build_tm_space_packet_frames(42, 4, <<0, 21>>, frame_size)
    partial_bytes = frame_one <> binary_part(frame_two, 0, 7)
    assert :ok = :gen_tcp.send(socket, partial_bytes)

    assert_eventually(fn ->
      count_for_mission(TransferFrameRecordRow, :frame_record_id, mission_id) == 1
    end)

    assert count_for_mission(TelemetrySampleRow, :sample_id, mission_id) == 0

    log =
      capture_log(fn ->
        Process.exit(receiver_pid, :kill)

        assert_eventually(fn ->
          {:ok, snapshot} =
            Engine.path_runtime_snapshot(
              mission_id,
              realized_contact.realized_contact_id,
              path_id
            )

          [provider_snapshot] = snapshot.provider_runtimes

          provider_snapshot.connected? == false and
            is_binary(provider_snapshot.last_ingress_error)
        end)

        :gen_tcp.close(socket)
      end)

    assert log =~ "TCP provider receiver exited for #{provider_binding_id}: :killed"

    {:ok, replacement_socket} =
      :gen_tcp.connect(~c"127.0.0.1", port, [:binary, packet: 0, active: false])

    on_exit(fn ->
      :gen_tcp.close(replacement_socket)
    end)

    assert :ok = :gen_tcp.send(replacement_socket, frame_one <> frame_two)

    assert_eventually(fn ->
      count_for_mission(TelemetrySampleRow, :sample_id, mission_id) == 1
    end)

    assert {:ok, recovered_snapshot} =
             Engine.path_runtime_snapshot(
               mission_id,
               realized_contact.realized_contact_id,
               path_id
             )

    [recovered_provider_runtime_snapshot] = recovered_snapshot.provider_runtimes
    assert recovered_provider_runtime_snapshot.connected? == true
    assert recovered_provider_runtime_snapshot.downlink_message_count == 3

    assert recovered_provider_runtime_snapshot.ingress_executor.processed_count ==
             recovered_provider_runtime_snapshot.ingress_journal_consumer.acknowledged_batches

    assert recovered_provider_runtime_snapshot.ingress_persistence_projector.persisted_count ==
             recovered_provider_runtime_snapshot.ingress_journal_consumer.acknowledged_batches

    assert_eventually(fn ->
      {:ok, snapshot} =
        Engine.path_runtime_snapshot(
          mission_id,
          realized_contact.realized_contact_id,
          path_id
        )

      [provider_snapshot] = snapshot.provider_runtimes

      captured_bytes = byte_size(partial_bytes <> frame_one <> frame_two)

      provider_snapshot.ingress_journal.cursors.processing == captured_bytes and
        provider_snapshot.ingress_journal.cursors.archive == captured_bytes
    end)

    assert count_for_mission(ProtocolAnomalyRow, :anomaly_id, mission_id) == 0

    sessions =
      RawEvidenceRow
      |> where([row], row.mission_id == ^mission_id)
      |> Repo.all()
      |> Enum.map(& &1.metadata["transport_session_id"])
      |> Enum.uniq()

    assert length(sessions) == 2
    assert Enum.all?(sessions, &is_binary/1)

    assert :ok =
             Engine.stop_realized_contact_sync(
               mission_id,
               realized_contact.realized_contact_id
             )
  end

  test "tcp capture uses journal admission while legacy paths retain capacity notifications" do
    source =
      __DIR__
      |> Elixir.Path.join(
        "../../../../../../../cadence_mission_runtime/lib/cadence/mission_runtime/provider_adapters/tcp_socket.ex"
      )
      |> Elixir.Path.expand()
      |> File.read!()

    refute source =~ "Process.sleep"
    refute source =~ "@backpressure_poll_ms"
    assert source =~ "ProviderIngressExecutor.notify_when_below"
    assert source =~ ":provider_ingress_capacity_available"
    assert source =~ "IngressJournal.append_stream"
  end

  defp connection_intervals(org, mission, transport_id) do
    ObservableIntervals.connection_state_intervals(org, mission,
      observable_id: "comms.transport.connection_state",
      transport_id: transport_id
    )
  end

  defp with_connection_writer_suspended(fun) do
    writer = Process.whereis(ConnectionStateWriter)
    :ok = :sys.suspend(writer)

    try do
      fun.()
    after
      :ok = :sys.resume(writer)
    end
  end

  defp assert_eventually(fun, attempts \\ 20)

  defp assert_eventually(_fun, 0), do: flunk("condition was not satisfied in time")

  defp assert_eventually(fun, attempts) when is_function(fun, 0) do
    if fun.() do
      :ok
    else
      Process.sleep(50)
      assert_eventually(fun, attempts - 1)
    end
  end

  defp assert_receive_bytes(expected_bytes, received_bytes \\ 0, events \\ [])

  defp assert_receive_bytes(expected_bytes, received_bytes, events)
       when received_bytes == expected_bytes,
       do: Enum.reverse(events)

  defp assert_receive_bytes(expected_bytes, received_bytes, events) do
    receive do
      {:tcp_receive_event, [:cadence, :provider_adapters, :tcp_socket, :receive], measurements,
       metadata} ->
        next_received_bytes = received_bytes + measurements.byte_count

        if next_received_bytes > expected_bytes do
          flunk("received telemetry reported more bytes than the sent payload")
        end

        assert_receive_bytes(
          expected_bytes,
          next_received_bytes,
          [{measurements, metadata} | events]
        )
    after
      1_000 ->
        flunk("did not observe #{expected_bytes} received bytes; saw #{received_bytes}")
    end
  end

  defp unique_id(prefix) do
    prefix <> "-" <> Integer.to_string(System.unique_integer([:positive]))
  end

  defp count_for_mission(schema, field, mission_id) do
    schema
    |> where([row], row.mission_id == ^mission_id)
    |> Repo.aggregate(:count, field)
  end

  defp build_space_packet(apid, sequence_count, packet_data) do
    packet_length = byte_size(packet_data) - 1

    <<
      0::3,
      0::1,
      0::1,
      apid::11,
      3::2,
      sequence_count::14,
      packet_length::16,
      packet_data::binary
    >>
  end

  defp build_tm_space_packet_frames(apid, sequence_count, packet_data, frame_size) do
    packet = build_space_packet(apid, sequence_count, packet_data)

    sdu = %SDUOctets{
      profile: :tm,
      scid: 11,
      vcid: 2,
      map_id: nil,
      direction: :downlink,
      sdu_kind_hint: :space_packet,
      octets: packet,
      quality: :good,
      source_frames: [],
      timestamp: nil,
      meta: %{}
    }

    {:ok, segmentation_state} = Segmentation.init([])

    {:ok, encoded_frames, _segmentation_state} =
      Segmentation.segment_encode(
        sdu,
        %{frame_size: frame_size, ocf_length: 0},
        segmentation_state,
        []
      )

    for <<frame::binary-size(^frame_size) <- encoded_frames>>, do: frame
  end
end

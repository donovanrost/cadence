defmodule Cadence.Runtime.RelayHandoffE2ETest do
  @moduledoc """
  #1078 P5 slice E1b-2, end to end. A relay endpoint (craft R, SCID 11) declares craft A (SCID 21)
  in `relay.origin_spacecraft_ids`. A's TM frames arrive on R's endpoint, in R's journal stream.
  R's partition decodes them; A's own partition (its managed source endpoint) processes the
  packets: A's revision, plans and limit, with the relayed origin descriptor. Then the crash window
  of DECISIONS #99, for the relayed path: A's effects were written but its semantic state didn't
  survive, and R's journal replays the same bytes (as one batch, and re-cut mid-frame): the
  replay-safe ids are the relay stream's journal positions, so every id is the one written before.
  """
  use Cadence.RuntimeCase, async: false

  import Ecto.Query
  import ExUnit.CaptureLog

  alias Cadence.Alarms.{EpisodeEventRow, EpisodeRow}
  alias Cadence.Applications.SpacecraftConfiguration.{Drafts, Review}
  alias Cadence.Applications.TelemetryDecomFixtures, as: Fixtures
  alias Cadence.Catalog.SpacecraftConfigurationInput
  alias Cadence.CompositionFixtures
  alias Cadence.Control.Activations, as: ControlActivations
  alias Cadence.Control.Configuration
  alias Cadence.Control.MissionRuntime, as: ControlMissionRuntime
  alias Cadence.Governance.ActivationPolicy
  alias Cadence.Ingress.RawEvidence
  alias Cadence.Management.Activations
  alias Cadence.Platform.ReplayId
  alias Cadence.Protocol.Origin
  alias Cadence.Runtime.{MissionCoordinator, PartitionKey, PartitionOwner, Persistence}
  alias Cadence.SourceEndpoints
  alias Cadence.SpacecraftStore
  alias CCSDS.Core.SDUOctets
  alias CCSDS.SDLP.TM.Segmentation

  @limited_yaml """
  packets:
    - name: HEALTH
      apid: 42
      items:
        - name: mode
          data_type: uint
          bit_offset: 0
          bit_size: 8
          limits:
            yellow_high: 5
            red_high: 20
        - name: aux
          data_type: uint
          bit_offset: 8
          bit_size: 8
          limits:
            yellow_high: 5
            red_high: 20
  commands: []
  """

  @frame_size 10
  @stream "relay-e2e-stream"
  @relay_scid 11
  @origin_scid 21
  @semantic_tables ["semantic_runtime_heads", "semantic_runtime_snapshots"]

  setup do
    org = "org-relay-e2e-#{System.unique_integer([:positive])}"
    mid = "mission-relay-e2e-#{System.unique_integer([:positive])}"

    # A, the origin craft: its telemetry is bound to its managed source endpoint.
    {origin, revision, _primary} = Fixtures.setup_imported_mission!(org, mid)
    {:ok, origin} = SpacecraftStore.update_spacecraft(org, %{origin | scid: @origin_scid})
    {:ok, managed} = SourceEndpoints.ensure_managed_source_endpoint(org, origin)

    # R, the relay craft, on its own endpoint, declaring A.
    relay_craft = Fixtures.persist_spacecraft!(org, mid, display_name: "Relay")

    {:ok, relay_craft} =
      SpacecraftStore.update_spacecraft(org, %{relay_craft | scid: @relay_scid})

    relay_endpoint =
      Fixtures.persist_source_endpoint!(org, mid, relay_craft.spacecraft_id,
        display_name: "Relay endpoint"
      )

    {:ok, relay_endpoint} =
      SourceEndpoints.write_relay(org, mid, relay_endpoint.source_endpoint_id, %{
        "origin_spacecraft_ids" => [origin.spacecraft_id]
      })

    {:ok, mission} = Cadence.Missions.fetch_mission(org, mid)
    scope = Fixtures.user_scope(org, "operator")
    policy = ActivationPolicy.load(org, mid)

    {:ok, _} =
      ActivationPolicy.save(scope, mid, policy.token, %{
        "value" => %{"approval_requirement" => "direct"}
      })

    c = %{
      org: org,
      mission: mission,
      scope: scope,
      origin: origin,
      origin_endpoint: managed,
      relay: relay_craft,
      endpoint: relay_endpoint
    }

    configure(c, revision.catalog_revision_id)

    limited =
      Fixtures.persist_imported_revision!(org, mid, revision_label: "Limits", yaml: @limited_yaml)

    profile = profile!(c, revision.catalog_revision_id)

    apply!(c, [
      update(
        "spacecraft_profile",
        profile,
        "composition_id",
        pin!(c, limited.catalog_revision_id)
      )
    ])

    readmit!(c)

    on_exit(fn -> Cadence.Runtime.stop_mission(mid) end)
    c
  end

  test "a relay's frame for another craft is processed by that craft's partition", c do
    result = ingest!(evidence(c, frames(mode: 50, aux: 0, sequence: 1), 0))

    # The relay's own partition kept nothing of A's: its packets are A's, handed off.
    assert result.packet_records == []
    assert [relayed] = result.relayed_results

    # A's partition applied A's limit.
    assert transition?(relayed, :critical)
    assert Enum.all?(relayed.outputs, &(&1.spacecraft_id == c.origin.spacecraft_id))

    [packet] = relayed.packet_records
    assert packet.source_endpoint_ref == c.origin_endpoint.source_endpoint_id
    assert packet.spacecraft_id == c.origin.spacecraft_id

    assert %{
             v: 1,
             kind: :relayed,
             scid: @origin_scid,
             relay: %{
               via_source_endpoint_id: relay_endpoint,
               via_scid: @relay_scid
             },
             source_endpoint_id: relay_endpoint
           } = Origin.from_packet(packet)

    assert relay_endpoint == c.endpoint.source_endpoint_id
    assert [%{state: "active"}] = episodes(c)
  end

  test "the relay's own frames still go to the relay's partition", c do
    result = ingest!(evidence(c, frames(mode: 1, aux: 0, sequence: 1, scid: @relay_scid), 0))

    assert [%{spacecraft_id: relay_id}] = result.packet_records
    assert relay_id == c.relay.spacecraft_id
    assert Map.get(result, :relayed_results, []) == []
  end

  test "a replay after the crash window, as one batch or re-cut, finds the same ids", c do
    raise_frames = frames(mode: 50, aux: 0, sequence: 1)
    clear_frames = frames(mode: 0, aux: 0, sequence: 2)
    clear_at = byte_size(raise_frames)

    log =
      capture_log(fn ->
        assert [r1] = ingest!(evidence(c, raise_frames, 0)).relayed_results
        assert transition?(r1, :critical)
        assert [r2] = ingest!(evidence(c, clear_frames, clear_at)).relayed_results
        assert transition?(r2, :normal)
        first = effect_ids(c)

        assert [_episode] = first.episodes
        assert length(first.events) == 2
        assert Enum.all?(first.episodes ++ first.events, &match?({:ok, _}, ReplayId.parse(&1)))

        # The crash window: A's effects were written, its semantic state wasn't. R's journal replays
        # the first frame; A re-derives the raise and finds the ids it already wrote.
        crash_window!(c)
        assert [again] = ingest!(evidence(c, raise_frames, 0)).relayed_results
        assert transition?(again, :critical)
        assert effect_ids(c) == first
        assert [%{state: "cleared"}] = episodes(c)

        # The same replay, re-cut mid-frame: two evidences, the second starting inside a frame.
        crash_window!(c)
        cut = div(@frame_size, 2) + 1
        <<head::binary-size(^cut), tail::binary>> = raise_frames
        assert Map.get(ingest!(evidence(c, head, 0)), :relayed_results, []) == []
        assert [recut] = ingest!(evidence(c, tail, cut)).relayed_results
        assert transition?(recut, :critical)
        assert effect_ids(c) == first
        assert [%{state: "cleared"}] = episodes(c)
      end)

    refute log =~ "MM_REPLAY_ID_CONFLICT"
  end

  # The gate for the shared stream: A's recovery makes the relay's journal consumer re-read the
  # stream from its durable resume point into R's LIVE partition. R already applied its own
  # frames, and must not apply them again; A, recovered from nothing, applies its own, once.
  test "A's recovery rewinds the relay's stream: R's state and ids are unchanged, A's exactly-once",
       c do
    r_frame = frames(mode: 50, aux: 0, sequence: 1, scid: @relay_scid)
    a_frame = frames(mode: 50, aux: 0, sequence: 2)
    a_at = byte_size(r_frame)

    log =
      capture_log(fn ->
        r_first = ingest!(evidence(c, r_frame, 0))
        assert transition?(r_first, :critical)
        assert [a_first] = ingest!(evidence(c, a_frame, a_at)).relayed_results
        assert transition?(a_first, :critical)
        first = effect_ids(c)
        assert length(first.episodes) == 2

        # A recovers from nothing (its effects were written, its state was not); R is untouched.
        crash_window!(c)

        # The consumer restarts and re-reads the stream from the start into R, then A's frames.
        r_again = ingest!(evidence(c, r_frame, 0))

        # R's own frame was applied before: its state is not touched again.
        assert r_again.semantic_result.parameter_updates == []
        assert r_again.semantic_result.monitoring_results == []
        assert [_one_packet] = r_again.packet_records

        # A's frame is handed to A again: A, recovered, applies it, once, with the same ids.
        assert [a_again] = ingest!(evidence(c, a_frame, a_at)).relayed_results
        assert transition?(a_again, :critical)
        assert effect_ids(c) == first
      end)

    refute log =~ "MM_REPLAY_ID_CONFLICT"
  end

  # The decoder, too: R holds the start of a frame when the stream is read again from its start.
  test "a rewind gives the relay's partition a fresh decoder", c do
    frame = frames(mode: 1, aux: 0, sequence: 1, scid: @relay_scid)
    cut = div(@frame_size, 2)
    <<head::binary-size(^cut), _tail::binary>> = frame

    # R holds half a frame, then the stream is read again from the frame's start.
    refute Map.has_key?(ingest!(evidence(c, head, 0)), :relayed_results)
    again = ingest!(evidence(c, frame, 0))

    # Without a fresh decoder the held half would be prepended to the whole frame: garbage.
    assert [%{spacecraft_id: relay_id}] = again.packet_records
    assert relay_id == c.relay.spacecraft_id
    assert again.protocol_anomalies == []
  end

  test "the same evidence retried (a lost acknowledgement) is not applied twice", c do
    evidence = evidence(c, frames(mode: 50, aux: 0, sequence: 1), 0)

    first = ingest!(evidence)
    assert [%{outputs: outputs}] = first.relayed_results

    again = ingest!(evidence)
    assert [%{outputs: ^outputs}] = again.relayed_results
    assert length(episodes(c)) == 1
  end

  test "a relay's frame for an SCID outside its set is refused, never handed off", c do
    result = ingest!(evidence(c, frames(mode: 50, aux: 0, sequence: 1, scid: 99), 0))

    assert result.packet_records == []
    assert Map.get(result, :relayed_results, []) == []
    assert episodes(c) == []
  end

  # --- helpers --------------------------------------------------------------------------------

  defp ingest!(evidence) do
    {:ok, result} = Cadence.process_telemetry_ingress(evidence)

    # The result persists with the results of the partitions its packets were handed to.
    :ok = Persistence.persist_semantic_processing_results([result])

    result
  end

  defp transition?(%{semantic_result: %{monitoring_results: results}}, to),
    do: Enum.any?(results, &match?(%{transition: %{to: ^to}}, &1))

  defp transition?(_result, _to), do: false

  defp episodes(c),
    do: Repo.all(from(e in EpisodeRow, where: e.mission_id == ^c.mission.mission_id))

  defp effect_ids(c) do
    mission = c.mission.mission_id

    %{
      episodes:
        Repo.all(from(e in EpisodeRow, where: e.mission_id == ^mission, select: e.episode_id))
        |> Enum.sort(),
      events:
        Repo.all(from(e in EpisodeEventRow, where: e.mission_id == ^mission, select: e.event_id))
        |> Enum.sort()
    }
  end

  # A's effects were written but its semantic state was lost: its snapshot rows go, and A's own
  # partition (not the relay's) is killed and recovers from nothing.
  defp crash_window!(c) do
    for table <- Enum.reverse(@semantic_tables) do
      Repo.query!("DELETE FROM #{table} WHERE mission_id = $1", [c.mission.mission_id])
    end

    Repo.delete_all(
      from(row in "semantic_latest_alarm_states", where: row.mission_id == ^c.mission.mission_id)
    )

    key = %PartitionKey{affinity: :source_endpoint, value: c.origin_endpoint.source_endpoint_id}
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key)
    Process.exit(owner, :kill)

    assert_eventually(fn ->
      match?({:ok, pid} when pid != owner, PartitionOwner.lookup(c.mission.mission_id, key))
    end)
  end

  # The evidence arrives on the relay's endpoint, in the relay's journal stream.
  defp evidence(c, bytes, offset) do
    RawEvidence.new(%{
      mission_id: c.mission.mission_id,
      source_endpoint_ref: c.endpoint.source_endpoint_id,
      spacecraft_id: c.relay.spacecraft_id,
      protocol_family: :tm,
      receipt_time: ~U[2026-11-17 01:00:00.000000Z],
      receipt_times: records(offset, byte_size(bytes)),
      raw: bytes,
      metadata: %{
        "journal_stream_id" => @stream,
        "journal_start_offset" => offset,
        "journal_end_offset" => offset + byte_size(bytes),
        frame_size: @frame_size,
        ocf_length: 0
      }
    })
  end

  defp records(offset, size) do
    for start <- offset..(offset + size - 1)//2,
        do: {start, DateTime.add(~U[2026-11-17 01:00:00.000000Z], start, :millisecond)}
  end

  # One TM frame of A's by default (SCID 21), on the relay's endpoint.
  defp frames(opts) do
    mode = Keyword.fetch!(opts, :mode)
    aux = Keyword.fetch!(opts, :aux)
    sequence = Keyword.fetch!(opts, :sequence)
    scid = Keyword.get(opts, :scid, @origin_scid)

    packet = <<0::3, 0::1, 0::1, 42::11, 3::2, sequence::14, 1::16, mode::8, aux::8>>

    sdu = %SDUOctets{
      profile: :tm,
      scid: scid,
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

    {:ok, state} = Segmentation.init([])

    {:ok, encoded, _state} =
      Segmentation.segment_encode(sdu, %{frame_size: @frame_size, ocf_length: 0}, state, [])

    IO.iodata_to_binary(encoded)
  end

  defp readmit!(c) do
    reconciler = ControlMissionRuntime.reconciler_name(c.mission.mission_id)
    old = GenServer.whereis(reconciler)
    Process.exit(old, :kill)

    assert_eventually(fn ->
      pid = GenServer.whereis(reconciler)

      pid not in [nil, old] and
        match?(
          %{applied_generation: g, last_error: nil} when is_integer(g),
          GenServer.call(pid, :snapshot)
        )
    end)

    {:ok, spec} = MissionCoordinator.active_spec(c.mission.mission_id)
    spec
  end

  defp assert_eventually(fun, attempts \\ 100)
  defp assert_eventually(_fun, 0), do: flunk("condition was not satisfied in time")

  defp assert_eventually(fun, attempts) do
    if fun.() do
      :ok
    else
      Process.sleep(50)
      assert_eventually(fun, attempts - 1)
    end
  end

  # Both crafts take the profile (D3, #544: it pins its catalog's composition).
  defp profile!(c, catalog) do
    id = "profile-relay-e2e-#{System.unique_integer([:positive])}"

    apply!(c, [
      %{
        kind: "spacecraft_profile",
        action: :create,
        entity_id: id,
        document: %{
          "display_name" => "Relay e2e profile",
          "downlink_protocol" => "tm",
          "uplink_protocol" => "tc",
          "composition_id" => pin!(c, catalog),
          "frame_parameters" => %{"frame_size" => @frame_size, "ocf_length" => 0}
        }
      }
    ])

    for craft <- [c.origin, c.relay] do
      apply!(c, [
        %{
          kind: "spacecraft",
          action: :update,
          entity_id: craft.spacecraft_id,
          changes: [
            %{path: "spacecraft_type_id", value: id},
            %{path: "spacecraft_type_version", value: 1}
          ]
        }
      ])
    end

    id
  end

  defp pin!(c, catalog), do: CompositionFixtures.pin!(c.org, c.mission.mission_id, catalog)

  defp update(kind, id, path, value),
    do: %{kind: kind, action: :update, entity_id: id, changes: [%{path: path, value: value}]}

  defp apply!(c, ops) do
    {:ok, staged} = Configuration.stage(c.scope, c.mission.mission_id, %{summary: "E2E"}, ops)

    {:ok, %{state: :applied}} =
      Configuration.submit(c.scope, c.mission.mission_id, staged.change_set_id, %{
        reason: "Relay hand-off end-to-end test",
        expected_version: staged.version,
        acknowledged_holds: true
      })
  end

  # Both crafts' telemetry on, one approved activation for the pair.
  defp configure(c, catalog) do
    crafts = [c.origin, c.relay]

    for craft <- crafts do
      :ok =
        Fixtures.change_set_switches!(c.org, c.mission.mission_id, craft.spacecraft_id, %{
          "telemetry_enabled" => true,
          "commanding_enabled" => true
        })
    end

    document =
      Map.merge(SpacecraftConfigurationInput.empty(), %{
        "catalog_revision_id" => catalog,
        "handled_apids" => [42]
      })

    tokens =
      for craft <- crafts, into: %{} do
        current = Drafts.snapshot(c.mission, craft)

        {:ok, _} =
          Drafts.save(c.scope, c.mission.mission_id, craft.spacecraft_id, current.token, document)

        {craft.spacecraft_id, Drafts.snapshot(c.mission, craft).token}
      end

    {:ok, request} = Review.request_many(c.scope, c.mission.mission_id, tokens)
    {:ok, approved} = Activations.fetch_approved(request.activation_request_id)
    {:ok, %{status: :succeeded}} = ControlActivations.execute(approved)
  end
end

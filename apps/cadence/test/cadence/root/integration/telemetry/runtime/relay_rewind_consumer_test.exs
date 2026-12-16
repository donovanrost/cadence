# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.Engine.RelayRewindConsumerTest do
  @moduledoc """
  #1078 P5 slice E1b-2, through the real journal consumer and snapshot notifier. A relay's stream
  is shared by two partitions, the relay's (R) and its origin craft's (A). When A recovers from an
  older snapshot the notifier tells the consumer, which restarts and reads the stream again from
  the durable resume point into R's LIVE partition. Nothing may be applied twice: R's and A's
  semantic state, and every replay-safe id, are what they were before the recovery.

  The journal, the consumer and the notifier are the real ones; the executor is a stand-in that
  runs `Cadence.process_telemetry_ingress`, persists, and acknowledges with the executor's own
  `completion_progress/1` (so the acknowledgement names every gating partition, as the executor's
  does).
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport
  @moduletag :tmp_dir

  import Ecto.Query
  import ExUnit.CaptureLog

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey
  alias Cadence.MissionRuntime.Engine.{IngressJournalConsumer, PartitionOwner, Persistence}
  alias Cadence.MissionRuntime.Engine.{ProviderIngressExecutor, SemanticSnapshotNotifier}
  alias Cadence.MissionRuntime.IngressJournal.FileSystem, as: IngressJournal
  alias Cadence.RelayMissionFixture, as: Mission
  alias Cadence.Telemetry.Alarms.{EpisodeEventRow, EpisodeRow}
  alias CCSDS.Core.SDUOctets
  alias CCSDS.SDLP.TM.Segmentation

  @frame_size 10

  setup do
    # The notifier's `:pg` scope carries a partition's recovery to the consumers that gate on it.
    if Process.whereis(:cadence_semantic_snapshots) == nil,
      do: start_supervised!(SemanticSnapshotNotifier)

    %{c: Mission.setup!()}
  end

  test "A's recovery makes the consumer re-read the stream: nothing is applied twice", %{
    c: c,
    tmp_dir: dir
  } do
    journal = start_journal(c, dir)
    consumer = start_consumer(c, journal)

    log =
      capture_log(fn ->
        # A's frame (carried by R), A's snapshot, then R's own frame and A's second frame.
        append!(c, journal, frames(mode: 50, aux: 0, sequence: 1))
        wait_processed!()
        snapshot_now!(c, :origin)

        append!(c, journal, frames(mode: 50, aux: 0, sequence: 2, scid: 11))
        wait_processed!()
        append!(c, journal, frames(mode: 0, aux: 0, sequence: 3))
        wait_processed!()

        before = %{
          r: semantic_state(c, :relay),
          a: semantic_state(c, :origin),
          ids: effect_ids(c)
        }

        assert before.ids.episodes != []

        # A crashes and recovers from its snapshot (after the first frame); the notifier tells the
        # consumer, which replays the stream from the durable resume point.
        {:ok, a_owner} = PartitionOwner.lookup(c.mission.mission_id, key(c, :origin))
        Process.exit(a_owner, :kill)

        assert_eventually(fn ->
          match?(
            {:ok, pid} when pid != a_owner,
            PartitionOwner.lookup(c.mission.mission_id, key(c, :origin))
          )
        end)

        # The consumer stops to replay from the snapshot. Its supervisor restarts the journal and the
        # consumer together; the journal's read cursor is back at the durable resume point.
        assert_eventually(fn -> Process.alive?(consumer) == false end, 200)
        stop_supervised!({:consumer, Process.get(:consumer_name)})
        stop_supervised!({:journal, journal})
        start_journal(c, dir, journal)
        start_consumer(c, journal)
        wait_processed!()
        drain_until_quiet!()

        assert semantic_state(c, :relay) == before.r
        assert semantic_state(c, :origin) == before.a
        assert effect_ids(c) == before.ids
      end)

    refute log =~ "MM_REPLAY_ID_CONFLICT"
  end

  # --- the stand-in executor -------------------------------------------------------------------

  defp start_consumer(c, journal) do
    test_pid = self()
    executor = spawn(fn -> executor_loop(test_pid) end)
    on_exit(fn -> Process.exit(executor, :kill) end)

    name = :"relay_rewind_consumer_#{System.unique_integer([:positive])}"
    Process.put(:consumer_name, name)

    start_supervised!(
      {IngressJournalConsumer,
       name: name,
       mission_id: c.mission.mission_id,
       realized_contact_id: "contact-relay",
       path_id: "path-relay",
       provider_binding_id: "provider-relay",
       journal_name: journal,
       executor_name: executor,
       poll_interval_ms: 5,
       processing_max_batch_entries: 1},
      id: {:consumer, name}
    )
  end

  # Processes what the consumer enqueues exactly as the runtime does, persists it, and acknowledges
  # with the progress the executor would send.
  defp executor_loop(test_pid) do
    receive do
      {:"$gen_cast", {:enqueue, {:telemetry, %RawEvidence{} = evidence, _async, {pid, ref}}}} ->
        {:ok, result} = Cadence.IngressTestSupport.process_telemetry_ingress(evidence)
        :ok = Persistence.persist_semantic_processing_results([result])

        [{primary, _span, _completion}] =
          ProviderIngressExecutor.batch_entries(result, nil, {pid, ref})
          |> Enum.filter(fn {_result, _span, completion} -> completion end)

        send(
          pid,
          {:provider_ingress_persisted, self(), ref,
           ProviderIngressExecutor.completion_progress(primary)}
        )

        send(test_pid, {:processed, evidence.metadata["journal_start_offset"]})
        executor_loop(test_pid)
    end
  end

  defp wait_processed!, do: assert_receive({:processed, _offset}, 10_000)

  # The replay may take several evidences; wait until none has arrived for a while.
  defp drain_until_quiet!(quiet_ms \\ 1_500) do
    receive do
      {:processed, _offset} ->
        drain_until_quiet!(quiet_ms)
    after
      quiet_ms -> :ok
    end
  end

  # --- the mission -----------------------------------------------------------------------------

  defp start_journal(
         c,
         dir,
         name \\ :"relay_rewind_journal_#{System.unique_integer([:positive])}"
       ) do
    start_supervised!(
      {IngressJournal,
       name: name,
       mission_id: c.mission.mission_id,
       realized_contact_id: "contact-relay",
       path_id: "path-relay",
       provider_binding_id: "provider-relay",
       base_path: dir,
       durability: :sync,
       max_bytes: 1_024 * 1_024,
       segment_bytes: 64 * 1_024,
       checkpoint_interval_ms: 60_000},
      id: {:journal, name}
    )

    name
  end

  defp append!(c, journal, bytes) do
    {:ok, _entry} =
      IngressJournal.append(journal, bytes, ~U[2026-11-17 01:00:00.000000Z], %{
        mission_id: c.mission.mission_id,
        source_endpoint_ref: c.endpoint.source_endpoint_id,
        protocol_family: :tm,
        ingress_metadata: %{"frame_size" => @frame_size, "ocf_length" => 0}
      })
  end

  defp key(c, :origin),
    do: %PartitionKey{affinity: :source_endpoint, value: c.origin_endpoint.source_endpoint_id}

  defp key(c, :relay),
    do: %PartitionKey{affinity: :source_endpoint, value: c.endpoint.source_endpoint_id}

  # A snapshot when the cadence would not take one yet.
  defp snapshot_now!(c, which) do
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key(c, which))

    :sys.replace_state(owner, fn state ->
      %{
        state
        | semantic_snapshot_config: Keyword.put(state.semantic_snapshot_config, :idle_ms, 0)
      }
    end)

    send(owner, :semantic_snapshot_tick)
    _ = :sys.get_state(owner)
  end

  defp semantic_state(c, which) do
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key(c, which))
    state = :sys.get_state(owner).semantic_state
    craft = if which == :origin, do: c.origin.spacecraft_id, else: c.relay.spacecraft_id
    own? = fn {{_mission, spacecraft}, _id} -> spacecraft == craft end

    %{
      monitoring: state.monitoring_state |> Enum.filter(fn {k, _} -> own?.(k) end) |> Map.new(),
      latest:
        state.latest
        |> Enum.filter(fn {k, _} -> own?.(k) end)
        |> Map.new(fn {k, update} -> {k, {update.update_id, update.value}} end)
    }
  end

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

  defp assert_eventually(fun, attempts \\ 100) do
    cond do
      fun.() -> :ok
      attempts == 0 -> flunk("condition was not satisfied in time")
      true -> Process.sleep(50) && assert_eventually(fun, attempts - 1)
    end
  end

  defp frames(opts) do
    packet =
      <<0::3, 0::1, 0::1, 42::11, 3::2, Keyword.fetch!(opts, :sequence)::14, 1::16,
        Keyword.fetch!(opts, :mode)::8, Keyword.fetch!(opts, :aux)::8>>

    sdu = %SDUOctets{
      profile: :tm,
      scid: Keyword.get(opts, :scid, 21),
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
end

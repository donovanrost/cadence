defmodule Cadence.Telemetry.Storage.Storage.ObservationsCommittedTest do
  @moduledoc """
  R48a (QA-2303): a write batch publishes one `ObservationsCommitted` per source key, naming the
  observables and spacecraft it touched and one time-range hull per axis, not one fact per
  observable.
  """
  use Cadence.DataCase, async: true

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Platform.EventBus
  alias Cadence.Telemetry.Storage.Contracts.{Facts, ObservationsCommitted}
  alias Cadence.Telemetry.Storage.{CurrentValueStore, Storage}

  @t0 ~U[2026-12-18 12:00:00Z]

  defmodule Forwarder do
    @moduledoc false
    use GenServer

    def start_link(owner), do: GenServer.start_link(__MODULE__, owner)

    @impl true
    def init(owner), do: {:ok, owner}

    @impl true
    def handle_call({:cadence_fact, _topic, fact}, _from, owner) do
      send(owner, {:fact, fact})
      {:reply, :ok, owner}
    end

    @impl true
    def handle_cast(_message, owner), do: {:noreply, owner}
  end

  setup do
    suffix = System.unique_integer([:positive])
    organization_id = "org-fact-batch-#{suffix}"
    mission_id = "mission-fact-batch-#{suffix}"
    persist_mission_scope(organization_id, mission_id)

    bus =
      start_supervised!(%{
        id: :bus,
        start: {EventBus, :start_link, [[name: nil, delivery: :sync, before_notify: nil]]}
      })

    forwarder = start_supervised!({Forwarder, self()})
    :ok = Facts.subscribe(bus, forwarder)
    # Its own named store: this module is async, so it must not share the default name or table.
    store =
      CurrentValueStore.policy(
        module: CurrentValueStore.ETS,
        name: :"cvs_fact_batch_#{suffix}",
        child_id: :"cvs_fact_batch_#{suffix}",
        table_name: :"cvs_fact_batch_tbl_#{suffix}"
      )

    start_supervised!(CurrentValueStore.child_spec(store))

    policy =
      Storage.policy(
        [
          writer: Cadence.TestSupport.CapturingTelemetryStorageWriter,
          writer_opts: [test_pid: self()],
          realm: :flight,
          data_source_id: "managed_questdb_primary",
          binding_id: "default_flight_telemetry"
        ],
        current_value_store_policy: store,
        event_bus: bus
      )

    %{policy: policy, organization_id: organization_id, mission_id: mission_id}
  end

  defp sample(ctx, point, spacecraft, seconds) do
    at = DateTime.add(@t0, seconds)

    %Sample{
      sample_id: "sample-#{System.unique_integer([:positive])}",
      mission_id: ctx.mission_id,
      spacecraft_id: spacecraft,
      point_id: point,
      point_name: point,
      packet_definition_id: "packet-definition-1",
      packet_definition_version: 1,
      packet_id: "packet-#{seconds}",
      evidence_id: "evidence-#{seconds}",
      raw_value: seconds,
      engineering_value: seconds,
      quality_state: :good,
      generation_time: at,
      receipt_time: DateTime.add(at, 1),
      provenance: %{}
    }
  end

  defp persist(ctx, samples) do
    :ok =
      Storage.persist_samples(ctx.policy, samples,
        organization_id: ctx.organization_id,
        publish_facts?: true
      )
  end

  defp committed_facts do
    receive do
      {:fact, %ObservationsCommitted{} = fact} -> [fact | committed_facts()]
      {:fact, _other} -> committed_facts()
    after
      0 -> []
    end
  end

  test "one fact per source key names every observable, spacecraft and the hull per axis", ctx do
    persist(ctx, [
      sample(ctx, "HK.b", "sc-2", 10),
      sample(ctx, "HK.a", "sc-1", 30),
      sample(ctx, "HK.c", "sc-1", 20)
    ])

    assert [fact] = committed_facts()
    assert fact.observable_ids == ["HK.a", "HK.b", "HK.c"]
    assert fact.spacecraft_ids == ["sc-1", "sc-2"]

    assert Enum.sort_by(fact.time_ranges, & &1.axis) == [
             %{axis: :generation_time, from: DateTime.add(@t0, 10), to: DateTime.add(@t0, 30)},
             %{axis: :receipt_time, from: DateTime.add(@t0, 11), to: DateTime.add(@t0, 31)}
           ]
  end

  test "an observation without a spacecraft makes the fact concern every spacecraft", ctx do
    persist(ctx, [sample(ctx, "HK.a", "sc-1", 10), sample(ctx, "HK.b", nil, 11)])

    assert [%ObservationsCommitted{spacecraft_ids: :all, observable_ids: ["HK.a", "HK.b"]}] =
             committed_facts()
  end

  test "more spacecraft than the cap make the fact concern every spacecraft", ctx do
    max = ObservationsCommitted.max_spacecraft_ids()
    samples = for n <- 0..max, do: sample(ctx, "HK.a", "sc-#{n}", 10)
    persist(ctx, samples)
    assert [%ObservationsCommitted{spacecraft_ids: :all}] = committed_facts()
  end
end

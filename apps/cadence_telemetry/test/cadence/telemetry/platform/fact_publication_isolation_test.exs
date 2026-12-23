defmodule Cadence.Platform.FactPublicationIsolationTest do
  use Cadence.DataCase, async: true
  use GenServer

  alias Cadence.DataConnections.DataSources, as: DataSourceStore
  alias Cadence.DataConnections.DataSources.Contracts.DataSourceEvent
  alias Cadence.DataConnections.SourceHealth, as: SourceHealth
  alias Cadence.DataConnections.SourceHealth.Contracts.SourceHealthEvent
  alias Cadence.DataConnections.SourceWatermarks.Contracts.SourceWatermarkEvent
  alias Cadence.Flight.DataSources.DataSource
  alias Cadence.MissionRuntime.Engine.Contracts.ManagedRecordsPersisted
  alias Cadence.MissionRuntime.Engine.Persistence
  alias Cadence.Platform.EventBus

  alias Cadence.DataConnections.SourceWatermarks.WatermarkCoalescer

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Telemetry.Storage.Contracts.ObservationsCommitted
  alias Cadence.Telemetry.Storage.{CurrentValueStore, Storage}

  test "committed transitions for one source identity publish only to their selected bus" do
    suffix = System.unique_integer([:positive])
    organization_id = "org-fact-isolation-#{suffix}"
    mission_id = "mission-fact-isolation-#{suffix}"
    persist_mission_scope(organization_id, mission_id)

    bus_a = start_bus()
    bus_b = start_bus()

    start_fact_forwarder(:bus_a, bus_a, [
      Cadence.DataConnections.DataSources.Contracts.Facts,
      Cadence.DataConnections.SourceState.Contracts.Facts
    ])

    start_fact_forwarder(:bus_b, bus_b, [
      Cadence.DataConnections.DataSources.Contracts.Facts,
      Cadence.DataConnections.SourceState.Contracts.Facts
    ])

    data_source = %DataSource{
      data_source_id: "shared-source",
      organization_id: organization_id,
      mission_id: mission_id,
      isolation_level: :mission_isolated,
      kind: :projection,
      adapter: Cadence.Telemetry.Storage.Storage,
      metadata: %{revision: 1}
    }

    assert {:ok, _persisted_source} =
             DataSourceStore.persist_data_source(data_source, event_bus: bus_a)

    assert_fact(:bus_a, {:cadence, :data_sources, :facts}, DataSourceEvent)
    refute_any_fact()

    assert {:ok, _updated_source} =
             data_source
             |> Map.put(:metadata, %{revision: 2})
             |> DataSourceStore.persist_data_source(event_bus: bus_b)

    assert_fact(:bus_b, {:cadence, :data_sources, :facts}, DataSourceEvent)
    refute_any_fact()

    source_identity = %{
      organization_id: organization_id,
      mission_id: mission_id,
      logical_source: :telemetry,
      data_source_id: "shared-source",
      source_binding_id: "shared-binding",
      realm: :flight,
      dataset: "flight"
    }

    assert {:ok, %SourceHealthEvent{} = unavailable, _status} =
             source_identity
             |> Map.merge(%{
               source_health: :unavailable,
               reason: :timeout,
               observed_at: ~U[2026-08-19 12:00:00Z]
             })
             |> SourceHealth.record_source_health(event_bus: bus_a)

    assert_fact(:bus_a, {:cadence, :source_state, :facts}, unavailable)
    refute_any_fact()

    assert {:ok, %SourceHealthEvent{} = recovered, _status} =
             source_identity
             |> Map.merge(%{
               source_health: :healthy,
               reason: :source_recovered,
               observed_at: ~U[2026-08-19 12:01:00Z]
             })
             |> SourceHealth.record_source_health(event_bus: bus_b)

    assert_fact(:bus_b, {:cadence, :source_state, :facts}, recovered)
    refute_any_fact()

    assert [^recovered, ^unavailable] =
             SourceHealth.list_source_health_events(organization_id, mission_id)
  end

  test "captured storage policies and explicit persistence arities keep nested facts isolated" do
    suffix = System.unique_integer([:positive])
    organization_id = "org-storage-fact-isolation-#{suffix}"
    mission_id = "mission-storage-fact-isolation-#{suffix}"
    persist_mission_scope(organization_id, mission_id)

    bus_a = start_bus()
    bus_b = start_bus()

    fact_facades = [
      Cadence.Telemetry.Storage.Contracts.Facts,
      Cadence.DataConnections.DataSources.Contracts.Facts,
      Cadence.DataConnections.SourceState.Contracts.Facts,
      Cadence.MissionRuntime.Engine.Contracts.Facts
    ]

    start_fact_forwarder(:bus_a, bus_a, fact_facades)
    start_fact_forwarder(:bus_b, bus_b, fact_facades)

    # Its own named store: this module is async, so it must not share the default name or table.
    store_suffix = System.unique_integer([:positive])

    current_value_store_policy =
      CurrentValueStore.policy(
        module: Cadence.Telemetry.Storage.CurrentValueStore.ETS,
        name: :"cvs_fact_isolation_#{store_suffix}",
        child_id: :"cvs_fact_isolation_#{store_suffix}",
        table_name: :"cvs_fact_isolation_tbl_#{store_suffix}"
      )

    start_supervised!(CurrentValueStore.child_spec(current_value_store_policy))
    CurrentValueStore.reset(current_value_store_policy)

    policy_a = storage_policy(bus_a, current_value_store_policy)
    policy_b = storage_policy(bus_b, current_value_store_policy)

    assert :ok =
             Storage.persist_samples(policy_a, [sample("sample-a", mission_id, 1)],
               organization_id: organization_id,
               source_watermark_events?: true,
               publish_facts?: true
             )

    # A canonical first sighting stores no identity row, so it publishes no identity-state fact
    # (#689); the committed observations and the watermark are what readers hear.
    assert_fact(:bus_a, {:cadence, :telemetry, :facts}, ObservationsCommitted)

    # The watermark is coalesced (#690): its fact goes out, on the batch's own bus, at the flush.
    assert :ok = WatermarkCoalescer.flush()
    assert_fact(:bus_a, {:cadence, :source_state, :facts}, SourceWatermarkEvent)
    refute_any_fact()

    # The write landed: storage received this sample with its own identity.
    assert_received {:telemetry_storage_envelopes,
                     [
                       %{
                         sample_id: "sample-a",
                         mission_id: ^mission_id,
                         observation_identity_id: identity_a
                       }
                     ]}

    assert :ok =
             Storage.persist_samples(policy_b, [sample("sample-b", mission_id, 2)],
               organization_id: organization_id,
               source_watermark_events?: true,
               publish_facts?: true
             )

    assert_fact(:bus_b, {:cadence, :telemetry, :facts}, ObservationsCommitted)

    # The watermark is coalesced (#690): its fact goes out, on the batch's own bus, at the flush.
    assert :ok = WatermarkCoalescer.flush()
    assert_fact(:bus_b, {:cadence, :source_state, :facts}, SourceWatermarkEvent)
    refute_any_fact()

    assert_received {:telemetry_storage_envelopes,
                     [
                       %{
                         sample_id: "sample-b",
                         mission_id: ^mission_id,
                         observation_identity_id: identity_b
                       }
                     ]}

    assert is_binary(identity_a) and is_binary(identity_b) and identity_a != identity_b
    refute_received {:telemetry_storage_envelopes, _more}

    # First-seen rule (11-17): canonical first sightings write no identity-state row. Both writes
    # landed (storage received each sample and its identity above) and published on their own bus.
    assert Storage.list_observation_identity_states(mission_id) == []

    assert :ok = Persistence.persist_managed_runtime_records(bus_a, [], [], [])
    assert_fact(:bus_a, {:cadence, :runtime, :facts}, ManagedRecordsPersisted)
    refute_any_fact()

    assert :ok = Persistence.persist_managed_runtime_records(bus_b, [], [], [])
    assert_fact(:bus_b, {:cadence, :runtime, :facts}, ManagedRecordsPersisted)
    refute_any_fact()
  end

  defp storage_policy(event_bus, current_value_store_policy) do
    Storage.policy(
      [
        writer: Cadence.TestSupport.CapturingTelemetryStorageWriter,
        writer_opts: [test_pid: self()],
        organization_id: "unused-explicit-organization",
        realm: :flight,
        data_source_id: "managed_questdb_primary",
        binding_id: "default_flight_telemetry"
      ],
      current_value_store_policy: current_value_store_policy,
      event_bus: event_bus
    )
  end

  defp sample(sample_id, mission_id, minute) do
    at = DateTime.add(~U[2026-08-19 12:00:00Z], minute, :minute)

    %Sample{
      sample_id: sample_id,
      mission_id: mission_id,
      spacecraft_id: "spacecraft-1",
      point_id: "HK.counter",
      point_name: "HK.counter",
      packet_definition_id: "packet-definition-1",
      packet_definition_version: 1,
      packet_id: "packet-#{minute}",
      evidence_id: "evidence-#{minute}",
      raw_value: minute,
      engineering_value: minute,
      quality_state: :good,
      generation_time: at,
      receipt_time: DateTime.add(at, 1, :second),
      provenance: %{}
    }
  end

  defp start_fact_forwarder(bus_tag, event_bus, facades) do
    owner = self()

    forwarder =
      start_supervised!(%{
        id: {:fact_publication_forwarder, bus_tag, make_ref()},
        start:
          {__MODULE__, :start_link,
           [[owner: owner, bus_tag: bus_tag, event_bus: event_bus, facades: facades]]},
        restart: :temporary
      })

    assert_receive {:fact_forwarder_ready, ^bus_tag, ^forwarder}
    forwarder
  end

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts)
  end

  @impl true
  def init(opts) do
    owner = Keyword.fetch!(opts, :owner)
    bus_tag = Keyword.fetch!(opts, :bus_tag)
    event_bus = Keyword.fetch!(opts, :event_bus)
    facades = Keyword.fetch!(opts, :facades)

    Enum.each(facades, fn facade ->
      :ok = facade.subscribe(event_bus, self())
    end)

    send(owner, {:fact_forwarder_ready, bus_tag, self()})
    {:ok, %{owner: owner, bus_tag: bus_tag}}
  end

  @impl true
  def handle_call({:cadence_fact, topic, fact}, _from, state) do
    send(state.owner, {:fact_delivery, state.bus_tag, topic, fact})
    {:reply, :ok, state}
  end

  @impl true
  def handle_cast({:cadence_fact, topic, fact}, state) do
    send(state.owner, {:fact_delivery, state.bus_tag, topic, fact})
    {:noreply, state}
  end

  defp start_bus do
    start_supervised!(%{
      id: {:fact_publication_event_bus, make_ref()},
      start: {EventBus, :start_link, [[name: nil, delivery: :sync, before_notify: nil]]},
      restart: :temporary
    })
  end

  defp assert_fact(bus_tag, topic, expected) when is_struct(expected) do
    assert_receive {:fact_delivery, ^bus_tag, ^topic, ^expected}
  end

  defp assert_fact(bus_tag, topic, fact_module) when is_atom(fact_module) do
    assert_receive {:fact_delivery, ^bus_tag, ^topic, fact}
    assert fact.__struct__ == fact_module
  end

  defp refute_any_fact do
    refute_received {:fact_delivery, _bus_tag, _topic, _fact}
  end
end

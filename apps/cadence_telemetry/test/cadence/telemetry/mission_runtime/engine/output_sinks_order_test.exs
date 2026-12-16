defmodule Cadence.MissionRuntime.Engine.OutputSinksOrderTest do
  @moduledoc """
  The runtime's persistence order with the real sinks: the telemetry sink writes, the watermark
  sink merges the source watermarks, and only after every sink has persisted are the observation
  facts published. A probe after the watermark sink sees the merged watermark at its own
  `persist/4`, which precedes every `publish/3`.
  """
  use Cadence.DataCase, async: false

  alias Cadence.DataConnections.SourceWatermarks.Runtime.OutputSink, as: WatermarkSink
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.MissionRuntime.Engine.Sinks
  alias Cadence.Telemetry.Storage.CurrentValueStore
  alias Cadence.Telemetry.Storage.Runtime.OutputSink, as: TelemetrySink
  alias Cadence.Telemetry.Storage.Storage

  @org "org-sink-order"
  @mission "mission-sink-order"

  defmodule Probe do
    @moduledoc false
    @behaviour Cadence.MissionRuntime.Engine.Contracts.OutputSink

    alias Cadence.DataConnections.SourceWatermarks

    @impl true
    def init(test), do: test

    @impl true
    def persist(test, _prepared, _opts, persisted) do
      :ok = SourceWatermarks.flush_mission("mission-sink-order")

      statuses =
        SourceWatermarks.list_source_watermark_statuses("org-sink-order", "mission-sink-order")

      send(test, {:probe_persist, length(statuses), Map.keys(persisted) |> Enum.sort()})
      {:ok, persisted}
    end

    @impl true
    def publish(test, _opts, _persisted) do
      send(test, :probe_publish)
      :ok
    end
  end

  setup do
    persist_mission_scope(@org, @mission)
    table = :"sink_order_#{System.unique_integer([:positive])}"
    cvs = CurrentValueStore.policy(module: CurrentValueStore.ETS, table_name: table, name: table)
    start_supervised!(CurrentValueStore.child_spec(cvs))

    storage =
      Storage.policy(
        [
          writer: Cadence.TestSupport.CapturingTelemetryStorageWriter,
          writer_opts: [test_pid: self()],
          organization_id: @org,
          realm: :flight,
          data_source_id: "managed_questdb_primary",
          binding_id: "default_flight_telemetry",
          dashboard_runtime_invalidation?: false
        ],
        current_value_store_policy: cvs
      )

    %{storage: storage}
  end

  test "the watermark merge precedes the publish step, after the write", %{storage: storage} do
    sinks = [
      {TelemetrySink, storage},
      {WatermarkSink, nil},
      {Probe, self()}
    ]

    at = ~U[2026-12-15 12:00:00Z]

    sample = %Sample{
      sample_id: "sample-order",
      mission_id: @mission,
      spacecraft_id: "sc-1",
      point_id: "HK.a",
      point_name: "HK.a",
      packet_definition_id: "pd-1",
      packet_definition_version: 1,
      packet_id: "packet-1",
      evidence_id: "evidence-1",
      raw_value: 1,
      engineering_value: 1,
      quality_state: :good,
      generation_time: at,
      receipt_time: at,
      provenance: %{}
    }

    prepared = %{
      telemetry_samples: [sample],
      raw_evidence:
        struct!(RawEvidence,
          source_endpoint_ref: "station-a",
          receipt_time: at,
          mission_id: @mission
        )
    }

    assert :ok =
             Sinks.persist_all(sinks, [prepared],
               organization_id: @org,
               source_watermark_events?: true
             )

    assert_received {:telemetry_storage_envelopes, [_envelope]}
    assert_received {:probe_persist, 1, [:observation_envelopes, :source_watermarks]}
    assert_received :probe_publish
  end
end

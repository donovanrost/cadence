defmodule Cadence.Reads.Dashboards.Sources.OperationalObservablesKindsTest do
  # Mutates the kind registration in the application environment.
  use ExUnit.Case, async: false

  alias Cadence.Reads.Dashboards.Sources.OperationalObservables
  alias Cadence.Reads.Dashboards.Sources.OperationalObservables.{Kind, Kinds}

  # The catalog the source published before its kinds were registered by their owning areas
  # (areas S5a). The lists below are the old hard-coded ones; the registered kinds must produce
  # the same catalog. Supported products, backed ids and contracts follow registration order now
  # (the old order was incidental), so they compare as sets; the metric history contracts and the
  # aggregate frame order (pinned by the observable source tests) compare exactly.
  @supported_products [
    :constellation_health,
    :contacts_phase,
    :contacts_phase_history,
    :connection_state,
    :connection_state_history,
    :ground_station_antenna_pointing_state,
    :ground_station_antenna_pointing_state_history,
    :link_rf_lock_state,
    :link_rf_lock_state_history,
    :link_rf_frame_sync_state,
    :link_rf_frame_sync_state_history,
    :link_rf_metric,
    :link_rf_metric_history,
    :transport_bitrate,
    :transport_bitrate_history,
    :transport_execution_state_history,
    :managed_runtime_activity_history,
    :transport_runtime_activity_history,
    :ingress_processing_latency_history,
    :operational_metric_history,
    :operational_latest,
    :operational_state_history,
    :command_queue_depth,
    :ingress_processing_latency
  ]

  @backed_observable_ids [
    "comms.transport.downlink_bitrate",
    "comms.transport.uplink_bitrate",
    "comms.transport.execution_state",
    "commanding.queue_depth",
    "runtime.managed_activity",
    "runtime.transport_activity",
    "ingress.processing_latency_ms",
    "comms.transport.connection_state",
    "ground.station.connection_state",
    "ground.station.antenna_pointing_state",
    "link.rf_lock_state",
    "link.frame_sync_state",
    "link.snr_db",
    "link.eb_n0_db",
    "link.symbol_rate_sps",
    "link.doppler_hz",
    "contacts.phase"
  ]

  @metric_history_contracts [
    %{
      product: :link_rf_metric_history,
      observables: ["link.snr_db", "link.eb_n0_db", "link.symbol_rate_sps", "link.doppler_hz"],
      product_family: :link_rf
    },
    %{
      product: :transport_bitrate_history,
      observables: ["comms.transport.downlink_bitrate", "comms.transport.uplink_bitrate"],
      product_family: :transport_bitrate
    },
    %{
      product: :ingress_processing_latency_history,
      observables: ["ingress.processing_latency_ms"],
      product_family: :runtime_ingress
    }
  ]

  @source_backing_contracts [
    %{
      product: :contacts_phase,
      observables: ["contacts.phase"],
      product_family: :contacts,
      sampling: :latest,
      shape: :matrix
    },
    %{
      product: :transport_bitrate,
      observables: ["comms.transport.downlink_bitrate", "comms.transport.uplink_bitrate"],
      product_family: :transport_bitrate,
      sampling: :latest,
      shape: :matrix
    },
    %{
      product: :command_queue_depth,
      observables: ["commanding.queue_depth"],
      product_family: :commanding,
      sampling: :latest,
      shape: :matrix
    },
    %{
      product: :ingress_processing_latency,
      observables: ["ingress.processing_latency_ms"],
      product_family: :runtime_ingress,
      sampling: :latest,
      shape: :matrix
    },
    %{
      product: :connection_state,
      observables: ["comms.transport.connection_state", "ground.station.connection_state"],
      product_family: :connection_state,
      sampling: :latest,
      shape: :matrix
    },
    %{
      product: :ground_station_antenna_pointing_state,
      observables: ["ground.station.antenna_pointing_state"],
      product_family: :ground_station,
      sampling: :latest,
      shape: :matrix
    },
    %{
      product: :link_rf_lock_state,
      observables: ["link.rf_lock_state"],
      product_family: :link_rf,
      sampling: :latest,
      shape: :matrix
    },
    %{
      product: :link_rf_frame_sync_state,
      observables: ["link.frame_sync_state"],
      product_family: :link_rf,
      sampling: :latest,
      shape: :matrix
    },
    %{
      product: :link_rf_metric,
      observables: ["link.snr_db", "link.eb_n0_db", "link.symbol_rate_sps", "link.doppler_hz"],
      product_family: :link_rf,
      sampling: :latest,
      shape: :matrix
    },
    %{
      product: :operational_latest,
      observables: [
        "comms.transport.downlink_bitrate",
        "comms.transport.uplink_bitrate",
        "commanding.queue_depth",
        "ingress.processing_latency_ms",
        "comms.transport.connection_state",
        "ground.station.connection_state",
        "ground.station.antenna_pointing_state",
        "link.rf_lock_state",
        "link.frame_sync_state",
        "link.snr_db",
        "link.eb_n0_db",
        "link.symbol_rate_sps",
        "link.doppler_hz",
        "contacts.phase"
      ],
      product_family: :operational_latest,
      sampling: :latest,
      shape: :matrix
    },
    %{
      product: :contacts_phase_history,
      observables: ["contacts.phase"],
      product_family: :contacts,
      sampling: :event_history,
      shape: :events
    },
    %{
      product: :connection_state_history,
      observables: ["comms.transport.connection_state", "ground.station.connection_state"],
      product_family: :connection_state,
      sampling: :event_history,
      shape: :events
    },
    %{
      product: :ground_station_antenna_pointing_state_history,
      observables: ["ground.station.antenna_pointing_state"],
      product_family: :ground_station,
      sampling: :event_history,
      shape: :events
    },
    %{
      product: :link_rf_lock_state_history,
      observables: ["link.rf_lock_state"],
      product_family: :link_rf,
      sampling: :event_history,
      shape: :events
    },
    %{
      product: :link_rf_frame_sync_state_history,
      observables: ["link.frame_sync_state"],
      product_family: :link_rf,
      sampling: :event_history,
      shape: :events
    },
    %{
      product: :transport_execution_state_history,
      observables: ["comms.transport.execution_state"],
      product_family: :comms_transport,
      sampling: :event_history,
      shape: :events
    },
    %{
      product: :managed_runtime_activity_history,
      observables: ["runtime.managed_activity"],
      product_family: :runtime_managed,
      sampling: :event_history,
      shape: :events
    },
    %{
      product: :transport_runtime_activity_history,
      observables: ["runtime.transport_activity"],
      product_family: :runtime_transport,
      sampling: :event_history,
      shape: :events
    },
    %{
      product: :operational_state_history,
      observables: [
        "comms.transport.connection_state",
        "ground.station.connection_state",
        "link.rf_lock_state",
        "link.frame_sync_state",
        "ground.station.antenna_pointing_state",
        "comms.transport.execution_state",
        "runtime.managed_activity",
        "runtime.transport_activity",
        "contacts.phase"
      ],
      product_family: :operational_state,
      sampling: :event_history,
      shape: :events
    },
    %{
      product: :link_rf_metric_history,
      observables: ["link.snr_db", "link.eb_n0_db", "link.symbol_rate_sps", "link.doppler_hz"],
      product_family: :link_rf,
      sampling: :raw_series,
      shape: :wide
    },
    %{
      product: :transport_bitrate_history,
      observables: ["comms.transport.downlink_bitrate", "comms.transport.uplink_bitrate"],
      product_family: :transport_bitrate,
      sampling: :raw_series,
      shape: :wide
    },
    %{
      product: :ingress_processing_latency_history,
      observables: ["ingress.processing_latency_ms"],
      product_family: :runtime_ingress,
      sampling: :raw_series,
      shape: :wide
    },
    %{
      product: :operational_metric_history,
      observables: [
        "link.snr_db",
        "link.eb_n0_db",
        "link.symbol_rate_sps",
        "link.doppler_hz",
        "comms.transport.downlink_bitrate",
        "comms.transport.uplink_bitrate",
        "ingress.processing_latency_ms"
      ],
      product_family: :operational_metric,
      sampling: :raw_series,
      shape: :wide
    }
  ]

  describe "the registered kinds" do
    test "publish the catalog the hard-coded source published" do
      capabilities = OperationalObservables.capabilities()

      assert MapSet.new(capabilities.supported_products) == MapSet.new(@supported_products)
      assert length(capabilities.supported_products) == length(@supported_products)

      backed = capabilities.metadata.source_backed_observable_ids
      assert MapSet.new(backed) == MapSet.new(@backed_observable_ids)
      assert length(backed) == length(@backed_observable_ids)

      assert capabilities.metadata.metric_history_contracts == @metric_history_contracts

      contracts = capabilities.metadata.source_backing_contracts
      assert length(contracts) == length(@source_backing_contracts)
      assert normalized(contracts) == normalized(@source_backing_contracts)
    end

    test "implement the kind behaviour and register once" do
      modules = Kinds.modules()

      assert modules == Enum.uniq(modules)

      for module <- modules do
        assert {:module, ^module} = Code.ensure_loaded(module)
        assert Kind in (module.module_info(:attributes)[:behaviour] || [])
      end

      products = Enum.map(Kinds.products(), & &1.product)
      assert products == Enum.uniq(products)
    end

    test "are the only thing that backs an observable" do
      original = Application.fetch_env!(:cadence_reads, :operational_observable_kinds)

      on_exit(fn ->
        Application.put_env(:cadence_reads, :operational_observable_kinds, original)
      end)

      without_queue =
        Enum.reject(original, &(&1 == Cadence.Reads.CommandObservables.CommandQueueDepth))

      Application.put_env(:cadence_reads, :operational_observable_kinds, without_queue)

      refute OperationalObservables.backed_observable?("commanding.queue_depth")
      assert OperationalObservables.backed_observable?("contacts.phase")
      refute :command_queue_depth in OperationalObservables.capabilities().supported_products
    end
  end

  # The observable ids an aggregate contract unions follow registration order now.
  defp normalized(contracts) do
    contracts
    |> Enum.map(&%{&1 | observables: Enum.sort(&1.observables)})
    |> Enum.sort_by(& &1.product)
  end
end

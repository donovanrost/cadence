defmodule Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEventsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEvents

  test "builds canonical operational observable state envelopes" do
    observed_at = ~U[2026-06-30 12:10:00Z]

    event =
      ObservableOperationalEvents.from_operational_observable_state_snapshot(%{
        snapshot_id: "connection-snapshot-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        observable_id: "comms.transport.connection_state",
        resource_id: "transport-alpha",
        scope_kind: :transport,
        transport_id: "transport-alpha",
        source_endpoint_id: "endpoint-alpha",
        ground_station_id: "dss-14",
        link_id: "link-alpha",
        adapter_key: :tcp_socket,
        connection_state: :connected,
        replay_run_id: "replay-run-1",
        observed_at: observed_at
      })

    assert event.event_id ==
             "operational_event:connection_state_snapshot:replay-run-1:connection-snapshot-1"

    assert event.organization_id == "org-1"
    assert event.mission_id == "mission-1"
    assert event.occurred_at == observed_at
    assert event.recorded_at == observed_at
    assert event.effective_at == observed_at
    assert event.category == :comms
    assert event.kind == :operational_observable_state_changed
    assert event.subject == %{kind: :transport, id: "transport-alpha"}

    assert event.scope == %{
             logical_source: :operational_observables,
             scope_type: :transport,
             scope_ref: "transport-alpha",
             transport_id: "transport-alpha",
             source_endpoint_id: "endpoint-alpha",
             ground_station_id: "dss-14",
             link_id: "link-alpha",
             replay_run_id: "replay-run-1"
           }

    assert event.causality == %{
             correlation_id: "comms.transport.connection_state:transport-alpha",
             source_record_kind: :connection_state_snapshot,
             source_record_id: "connection-snapshot-1",
             replay_run_id: "replay-run-1"
           }

    assert event.current.observable_id == "comms.transport.connection_state"
    assert event.current.resource_id == "transport-alpha"
    assert event.current.connection_state == :connected
    assert event.current.observed_at == observed_at
  end

  test "builds canonical antenna pointing state envelopes" do
    observed_at = ~U[2026-06-30 12:10:05Z]

    event =
      ObservableOperationalEvents.from_operational_observable_state_snapshot(%{
        snapshot_id: "antenna-pointing-snapshot-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        observable_id: "ground.station.antenna_pointing_state",
        resource_id: "dss-14",
        scope_kind: :ground_station,
        source_endpoint_id: "endpoint-alpha",
        ground_station_id: "dss-14",
        link_id: "link-alpha",
        adapter_key: :antenna_adapter,
        state: :tracking,
        normalized_state: :green,
        observed_at: observed_at
      })

    assert event.event_id ==
             "operational_event:operational_observable_snapshot:antenna-pointing-snapshot-1"

    assert event.subject == %{kind: :ground_station, id: "dss-14"}

    assert event.causality == %{
             correlation_id: "ground.station.antenna_pointing_state:dss-14",
             source_record_kind: :operational_observable_snapshot,
             source_record_id: "antenna-pointing-snapshot-1"
           }

    assert event.current.observable_id == "ground.station.antenna_pointing_state"
    assert event.current.resource_id == "dss-14"
    assert event.current.scope_kind == :ground_station
    assert event.current.state == :tracking
    assert event.current.normalized_state == :green
    assert event.current.observed_at == observed_at
  end

  test "classifies canonical link state snapshots by operational source-record family" do
    observed_at = ~U[2026-06-30 12:10:10Z]

    rf_lock =
      ObservableOperationalEvents.from_operational_observable_state_snapshot(%{
        snapshot_id: "rf-lock-snapshot-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        observable_id: "link.rf_lock_state",
        resource_id: "link-alpha",
        scope_kind: :link,
        transport_id: "transport-alpha",
        source_endpoint_id: "endpoint-alpha",
        ground_station_id: "dss-14",
        link_id: "link-alpha",
        state: :locked,
        normalized_state: :green,
        replay_run_id: "replay-run-1",
        observed_at: observed_at
      })

    frame_sync =
      ObservableOperationalEvents.from_operational_observable_state_snapshot(%{
        snapshot_id: "frame-sync-snapshot-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        observable_id: "link.frame_sync_state",
        resource_id: "link-alpha",
        scope_kind: :link,
        transport_id: "transport-alpha",
        source_endpoint_id: "endpoint-alpha",
        ground_station_id: "dss-14",
        link_id: "link-alpha",
        state: :synchronized,
        normalized_state: :green,
        replay_run_id: "replay-run-1",
        observed_at: DateTime.add(observed_at, 5, :second)
      })

    assert rf_lock.event_id ==
             "operational_event:link_rf_lock_state_snapshot:replay-run-1:rf-lock-snapshot-1"

    assert rf_lock.causality.source_record_kind == :link_rf_lock_state_snapshot
    assert rf_lock.subject == %{kind: :link, id: "link-alpha"}
    assert rf_lock.current.observable_id == "link.rf_lock_state"
    assert rf_lock.current.state == :locked

    assert frame_sync.event_id ==
             "operational_event:link_frame_sync_state_snapshot:replay-run-1:frame-sync-snapshot-1"

    assert frame_sync.causality.source_record_kind == :link_frame_sync_state_snapshot
    assert frame_sync.subject == %{kind: :link, id: "link-alpha"}
    assert frame_sync.current.observable_id == "link.frame_sync_state"
    assert frame_sync.current.state == :synchronized
  end

  test "builds canonical operational observable metric envelopes" do
    observed_at = ~U[2026-06-30 12:10:30Z]

    event =
      ObservableOperationalEvents.from_operational_observable_metric_sample(%{
        sample_id: "rf-snr-sample-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        observable_id: "link.snr_db",
        resource_id: "link-alpha",
        scope_kind: :link,
        transport_id: "transport-alpha",
        source_endpoint_id: "endpoint-alpha",
        ground_station_id: "dss-14",
        link_id: "link-alpha",
        adapter_key: :rf_adapter,
        snr_db: 12.75,
        unit: "dB",
        replay_run_id: "replay-run-1",
        observed_at: observed_at
      })

    assert event.event_id ==
             "operational_event:operational_observable_snapshot:replay-run-1:rf-snr-sample-1"

    assert event.organization_id == "org-1"
    assert event.mission_id == "mission-1"
    assert event.occurred_at == observed_at
    assert event.recorded_at == observed_at
    assert event.effective_at == observed_at
    assert event.category == :comms
    assert event.kind == :operational_observable_metric_sampled
    assert event.subject == %{kind: :link, id: "link-alpha"}

    assert event.scope == %{
             logical_source: :operational_observables,
             scope_type: :link,
             scope_ref: "link-alpha",
             transport_id: "transport-alpha",
             source_endpoint_id: "endpoint-alpha",
             ground_station_id: "dss-14",
             link_id: "link-alpha",
             replay_run_id: "replay-run-1"
           }

    assert event.causality == %{
             correlation_id: "link.snr_db:link-alpha",
             source_record_kind: :operational_observable_snapshot,
             source_record_id: "rf-snr-sample-1",
             replay_run_id: "replay-run-1"
           }

    assert event.current.observable_id == "link.snr_db"
    assert event.current.resource_id == "link-alpha"
    assert event.current.snr_db == 12.75
    assert event.current.unit == "dB"
    assert event.current.observed_at == observed_at
  end

  test "preserves uplink bitrate metric values in canonical operational observable envelopes" do
    observed_at = ~U[2026-06-30 12:10:45Z]

    event =
      ObservableOperationalEvents.from_operational_observable_metric_sample(%{
        sample_id: "uplink-bitrate-sample-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        observable_id: "comms.transport.uplink_bitrate",
        resource_id: "transport-alpha",
        scope_kind: :transport,
        transport_id: "transport-alpha",
        source_endpoint_id: "endpoint-alpha",
        ground_station_id: "dss-14",
        link_id: "link-alpha",
        adapter_key: :tcp_socket,
        uplink_bitrate: 4_800.0,
        uplink_bitrate_bps: 4_800.0,
        unit: "bit/s",
        observed_at: observed_at
      })

    assert event.current.observable_id == "comms.transport.uplink_bitrate"
    assert event.current.resource_id == "transport-alpha"
    assert event.current.uplink_bitrate == 4_800.0
    assert event.current.uplink_bitrate_bps == 4_800.0
    assert event.current.unit == "bit/s"
    assert event.current.observed_at == observed_at
  end

  test "preserves RF Eb/N0 metric values in canonical operational observable envelopes" do
    observed_at = ~U[2026-06-30 12:11:00Z]

    event =
      ObservableOperationalEvents.from_operational_observable_metric_sample(%{
        sample_id: "rf-ebn0-sample-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        observable_id: "link.eb_n0_db",
        resource_id: "link-alpha",
        scope_kind: :link,
        transport_id: "transport-alpha",
        source_endpoint_id: "endpoint-alpha",
        ground_station_id: "dss-14",
        link_id: "link-alpha",
        adapter_key: :rf_adapter,
        eb_n0_db: 8.25,
        ebn0_db: 8.25,
        energy_per_bit_to_noise_density_db: 8.25,
        unit: "dB",
        replay_run_id: "replay-run-1",
        observed_at: observed_at
      })

    assert event.event_id ==
             "operational_event:operational_observable_snapshot:replay-run-1:rf-ebn0-sample-1"

    assert event.subject == %{kind: :link, id: "link-alpha"}
    assert event.causality.correlation_id == "link.eb_n0_db:link-alpha"
    assert event.current.observable_id == "link.eb_n0_db"
    assert event.current.resource_id == "link-alpha"
    assert event.current.eb_n0_db == 8.25
    assert event.current.ebn0_db == 8.25
    assert event.current.energy_per_bit_to_noise_density_db == 8.25
    assert event.current.unit == "dB"
    assert event.current.observed_at == observed_at
  end

  test "preserves RF symbol-rate metric values in canonical operational observable envelopes" do
    observed_at = ~U[2026-06-30 12:11:15Z]

    event =
      ObservableOperationalEvents.from_operational_observable_metric_sample(%{
        sample_id: "rf-symbol-rate-sample-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        observable_id: "link.symbol_rate_sps",
        resource_id: "link-alpha",
        scope_kind: :link,
        transport_id: "transport-alpha",
        source_endpoint_id: "endpoint-alpha",
        ground_station_id: "dss-14",
        link_id: "link-alpha",
        adapter_key: :rf_adapter,
        symbol_rate_sps: 1_024_000.0,
        symbol_rate: 1_024_000.0,
        symbols_per_second: 1_024_000.0,
        unit: "sym/s",
        replay_run_id: "replay-run-1",
        observed_at: observed_at
      })

    assert event.event_id ==
             "operational_event:operational_observable_snapshot:replay-run-1:rf-symbol-rate-sample-1"

    assert event.subject == %{kind: :link, id: "link-alpha"}
    assert event.causality.correlation_id == "link.symbol_rate_sps:link-alpha"
    assert event.current.observable_id == "link.symbol_rate_sps"
    assert event.current.resource_id == "link-alpha"
    assert event.current.symbol_rate_sps == 1_024_000.0
    assert event.current.symbol_rate == 1_024_000.0
    assert event.current.symbols_per_second == 1_024_000.0
    assert event.current.unit == "sym/s"
    assert event.current.observed_at == observed_at
  end

  test "preserves RF Doppler metric values in canonical operational observable envelopes" do
    observed_at = ~U[2026-06-30 12:11:30Z]

    event =
      ObservableOperationalEvents.from_operational_observable_metric_sample(%{
        sample_id: "rf-doppler-sample-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        observable_id: "link.doppler_hz",
        resource_id: "link-alpha",
        scope_kind: :link,
        transport_id: "transport-alpha",
        source_endpoint_id: "endpoint-alpha",
        ground_station_id: "dss-14",
        link_id: "link-alpha",
        adapter_key: :rf_adapter,
        doppler_hz: -42.5,
        frequency_offset_hz: -42.5,
        carrier_frequency_offset_hz: -42.5,
        unit: "Hz",
        replay_run_id: "replay-run-1",
        observed_at: observed_at
      })

    assert event.event_id ==
             "operational_event:operational_observable_snapshot:replay-run-1:rf-doppler-sample-1"

    assert event.subject == %{kind: :link, id: "link-alpha"}
    assert event.causality.correlation_id == "link.doppler_hz:link-alpha"
    assert event.current.observable_id == "link.doppler_hz"
    assert event.current.resource_id == "link-alpha"
    assert event.current.doppler_hz == -42.5
    assert event.current.frequency_offset_hz == -42.5
    assert event.current.carrier_frequency_offset_hz == -42.5
    assert event.current.unit == "Hz"
    assert event.current.observed_at == observed_at
  end
end

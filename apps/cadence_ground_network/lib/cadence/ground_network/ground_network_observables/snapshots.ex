defmodule Cadence.GroundNetwork.GroundNetworkObservables.Snapshots do
  @moduledoc """
  Ground network operational snapshots: connection, antenna pointing, link RF lock, frame sync and
  metrics, and transport bitrate, read from the projected operational intervals and samples.

  The query-option shaping and the metric conversion are the generic ones of
  `Cadence.Platform.IntervalSnapshots`; the observable ids and the state and
  connection snapshot shapes below are this area's.
  """

  alias Cadence.Platform.IntervalSnapshots
  alias Cadence.Platform.ObservableIntervals

  @connection_observable_ids [
    "comms.transport.connection_state",
    "ground.station.connection_state"
  ]
  @antenna_pointing_observable_ids ["ground.station.antenna_pointing_state"]
  @link_rf_lock_observable_ids ["link.rf_lock_state"]
  @link_rf_frame_sync_observable_ids ["link.frame_sync_state"]
  @link_rf_metric_observable_ids [
    "link.snr_db",
    "link.eb_n0_db",
    "link.symbol_rate_sps",
    "link.doppler_hz"
  ]
  @bitrate_observable_ids [
    "comms.transport.downlink_bitrate",
    "comms.transport.uplink_bitrate"
  ]

  @spec connection(binary(), binary(), keyword()) :: [map()]
  def connection(organization_id, mission_id, opts) do
    IntervalSnapshots.state_intervals(
      organization_id,
      mission_id,
      @connection_observable_ids,
      opts,
      &ObservableIntervals.connection_state_intervals/3,
      &connection_snapshot/1
    )
  end

  @spec antenna_pointing(binary(), binary(), keyword()) :: [map()]
  def antenna_pointing(organization_id, mission_id, opts) do
    IntervalSnapshots.state_intervals(
      organization_id,
      mission_id,
      @antenna_pointing_observable_ids,
      opts,
      &ObservableIntervals.operational_observable_state_intervals/3,
      &antenna_pointing_snapshot/1
    )
  end

  @spec transport_bitrate(binary(), binary(), keyword()) :: [map()]
  def transport_bitrate(organization_id, mission_id, opts) do
    IntervalSnapshots.metric(organization_id, mission_id, @bitrate_observable_ids, opts)
  end

  @spec link_rf_lock(binary(), binary(), keyword()) :: [map()]
  def link_rf_lock(organization_id, mission_id, opts) do
    IntervalSnapshots.state_intervals(
      organization_id,
      mission_id,
      @link_rf_lock_observable_ids,
      opts,
      &ObservableIntervals.link_rf_state_intervals/3,
      &rf_lock_snapshot/1
    )
  end

  @spec link_rf_frame_sync(binary(), binary(), keyword()) :: [map()]
  def link_rf_frame_sync(organization_id, mission_id, opts) do
    IntervalSnapshots.state_intervals(
      organization_id,
      mission_id,
      @link_rf_frame_sync_observable_ids,
      opts,
      &ObservableIntervals.link_rf_state_intervals/3,
      &rf_frame_sync_snapshot/1
    )
  end

  @spec link_rf_metric(binary(), binary(), keyword()) :: [map()]
  def link_rf_metric(organization_id, mission_id, opts) do
    IntervalSnapshots.metric(organization_id, mission_id, @link_rf_metric_observable_ids, opts)
  end

  defp connection_snapshot(interval) do
    payload = attr(interval, :payload) || %{}

    %{
      observable_id: attr(payload, :observable_id),
      resource_id: attr(payload, :resource_id) || attr(interval, :subject_id),
      transport_id: attr(payload, :transport_id),
      source_endpoint_id: attr(payload, :source_endpoint_id),
      ground_station_id: attr(payload, :ground_station_id),
      link_id: attr(payload, :link_id),
      adapter_key: attr(payload, :adapter_key),
      connection_state: attr(payload, :connection_state),
      observed_at: attr(interval, :starts_at),
      interval_id: attr(interval, :interval_id),
      source_event_id: attr(interval, :source_event_id),
      replay_run_id: attr(payload, :replay_run_id),
      interval: interval
    }
  end

  defp rf_lock_snapshot(interval) do
    payload = attr(interval, :payload) || %{}
    state = attr(payload, :state)

    interval
    |> state_snapshot(payload)
    |> Map.merge(%{lock_state: state, state: state})
  end

  defp rf_frame_sync_snapshot(interval) do
    payload = attr(interval, :payload) || %{}
    state = attr(payload, :state)

    interval
    |> state_snapshot(payload)
    |> Map.merge(%{frame_sync_state: state, state: state})
  end

  defp antenna_pointing_snapshot(interval) do
    payload = attr(interval, :payload) || %{}
    state = attr(payload, :state) || attr(payload, :normalized_state)

    interval
    |> state_snapshot(payload)
    |> Map.merge(%{antenna_pointing_state: state, state: state})
  end

  defp state_snapshot(interval, payload) do
    %{
      observable_id: attr(payload, :observable_id),
      resource_id: attr(payload, :resource_id) || attr(interval, :subject_id),
      transport_id: attr(payload, :transport_id),
      source_endpoint_id: attr(payload, :source_endpoint_id),
      ground_station_id: attr(payload, :ground_station_id),
      link_id: attr(payload, :link_id),
      link_assignment_id: attr(payload, :link_id),
      adapter_key: attr(payload, :adapter_key),
      normalized_state: attr(payload, :normalized_state),
      observed_at: attr(interval, :starts_at),
      interval_id: attr(interval, :interval_id),
      source_event_id: attr(interval, :source_event_id),
      replay_run_id: attr(payload, :replay_run_id),
      interval: interval
    }
  end

  defp attr(value, key), do: IntervalSnapshots.attr(value, key)
end

defmodule Cadence.Platform.OperationalEvents.Intervals.Snapshots do
  @moduledoc """
  The generic half of reading projected operational intervals and samples as snapshots: query-option
  shaping and the one conversion every observable kind shares (an operational event sample into a
  stable metric map). What a state or metric means (which observable ids, which extra keys) is the
  kind's own; the kinds call these with their ids.
  """

  alias Cadence.Platform.OperationalEvents.Intervals.ObservableMetrics

  @doc """
  The interval snapshots of `observable_ids`: `interval_fun` (an `Intervals.Observables` reader taking
  `(organization_id, mission_id, opts)`) is called with the state-interval options, and every interval
  goes through `convert`.
  """
  @spec state_intervals(
          binary(),
          binary(),
          [binary()],
          keyword(),
          (binary(), binary(), keyword() -> [map()]),
          (map() -> map())
        ) :: [map()]
  def state_intervals(organization_id, mission_id, observable_ids, opts, interval_fun, convert) do
    organization_id
    |> interval_fun.(mission_id, state_interval_opts(observable_ids, opts))
    |> Enum.map(convert)
  end

  @doc "Metric sample snapshots of `observable_ids`."
  @spec metric(binary(), binary(), [binary()], keyword()) :: [map()]
  def metric(organization_id, mission_id, observable_ids, opts) do
    organization_id
    |> ObservableMetrics.operational_observable_metric_samples(
      mission_id,
      metric_sample_opts(observable_ids, opts)
    )
    |> Enum.map(&metric_snapshot/1)
  end

  defp metric_sample_opts(observable_ids, opts) do
    [
      observable_id: observable_ids,
      from_time: Keyword.get(opts, :from),
      to_time: Keyword.get(opts, :to),
      replay_run_id: Keyword.get(opts, :replay_run_id),
      event_limit: Keyword.get(opts, :event_limit, 1_000),
      order: historical_order(opts)
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp state_interval_opts(observable_ids, opts) do
    [
      observable_id: observable_ids,
      from_time: Keyword.get(opts, :from),
      to_time: Keyword.get(opts, :to),
      replay_run_id: Keyword.get(opts, :replay_run_id),
      event_limit: Keyword.get(opts, :event_limit, 1_000),
      order: historical_order(opts)
    ]
    |> maybe_add_latest_at(opts)
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp historical_order(opts) do
    if Keyword.get(opts, :from) || Keyword.get(opts, :to), do: :asc, else: :desc
  end

  defp maybe_add_latest_at(interval_opts, opts) do
    if Keyword.get(opts, :from) || Keyword.get(opts, :to) do
      interval_opts
    else
      [{:at, Keyword.get(opts, :at, DateTime.utc_now())} | interval_opts]
    end
  end

  defp metric_snapshot(sample) do
    %{
      observable_id: attr(sample, :observable_id),
      mission_id: attr(sample, :mission_id),
      organization_id: attr(sample, :organization_id),
      resource_id: attr(sample, :resource_id),
      transport_id: attr(sample, :transport_id),
      spacecraft_id: attr(sample, :spacecraft_id),
      contact_id:
        attr(sample, :contact_id) ||
          attr(sample, :scheduled_contact_id) ||
          attr(sample, :realized_contact_id),
      source_endpoint_id: attr(sample, :source_endpoint_id),
      ground_station_id: attr(sample, :ground_station_id),
      link_id: attr(sample, :link_id),
      link_assignment_id: attr(sample, :link_id),
      adapter_key: attr(sample, :adapter_key),
      value: attr(sample, :value),
      unit: attr(sample, :unit),
      downlink_bitrate: attr(sample, :downlink_bitrate),
      downlink_bitrate_bps: attr(sample, :downlink_bitrate_bps),
      uplink_bitrate: attr(sample, :uplink_bitrate),
      uplink_bitrate_bps: attr(sample, :uplink_bitrate_bps),
      bitrate: attr(sample, :bitrate),
      snr_db: attr(sample, :snr_db),
      snr: attr(sample, :snr),
      signal_to_noise_ratio_db: attr(sample, :signal_to_noise_ratio_db),
      eb_n0_db: attr(sample, :eb_n0_db),
      ebn0_db: attr(sample, :ebn0_db),
      energy_per_bit_to_noise_density_db: attr(sample, :energy_per_bit_to_noise_density_db),
      symbol_rate_sps: attr(sample, :symbol_rate_sps),
      symbol_rate: attr(sample, :symbol_rate),
      symbols_per_second: attr(sample, :symbols_per_second),
      doppler_hz: attr(sample, :doppler_hz),
      doppler: attr(sample, :doppler),
      frequency_offset_hz: attr(sample, :frequency_offset_hz),
      carrier_frequency_offset_hz: attr(sample, :carrier_frequency_offset_hz),
      observed_at: attr(sample, :observed_at),
      source_event_id: attr(sample, :source_event_id),
      replay_run_id: attr(sample, :replay_run_id)
    }
  end

  @doc "Reads `key` from an atom- or string-keyed map; `nil` for anything else."
  @spec attr(term(), atom()) :: term()
  def attr(value, key) when is_map(value) and is_atom(key) do
    Map.get(value, key, Map.get(value, Atom.to_string(key)))
  end

  def attr(_value, _key), do: nil
end

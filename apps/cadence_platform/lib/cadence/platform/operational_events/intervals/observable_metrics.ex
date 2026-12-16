defmodule Cadence.Platform.OperationalEvents.Intervals.ObservableMetrics do
  @moduledoc """
  Metric samples of operational observables, one per `operational_observable_metric_sampled` event.
  """

  import Cadence.Platform.OperationalEvents.Intervals.Filters

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event

  @spec operational_observable_metric_samples(binary(), keyword()) :: [map()]
  def operational_observable_metric_samples(mission_id, opts \\ [])
      when is_binary(mission_id) and is_list(opts) do
    build_operational_observable_metric_samples(nil, mission_id, opts)
  end

  @spec operational_observable_metric_samples(binary(), binary(), keyword()) :: [map()]
  def operational_observable_metric_samples(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    build_operational_observable_metric_samples(organization_id, mission_id, opts)
  end

  defp build_operational_observable_metric_samples(organization_id, mission_id, opts) do
    organization_id
    |> operational_observable_metric_events(mission_id, opts)
    |> Enum.map(&operational_observable_metric_sample/1)
    |> maybe_filter_sample_payload(:observable_id, Keyword.get(opts, :observable_id))
    |> maybe_filter_sample_payload(:resource_id, Keyword.get(opts, :resource_id))
    |> maybe_filter_sample_payload(:scope_kind, Keyword.get(opts, :scope_kind))
    |> maybe_filter_sample_payload(:transport_id, Keyword.get(opts, :transport_id))
    |> maybe_filter_sample_payload(:spacecraft_id, Keyword.get(opts, :spacecraft_id))
    |> maybe_filter_sample_payload(
      :contact_id,
      Keyword.get(opts, :contact_id) || Keyword.get(opts, :scheduled_contact_id) ||
        Keyword.get(opts, :realized_contact_id)
    )
    |> maybe_filter_sample_payload(:source_endpoint_id, Keyword.get(opts, :source_endpoint_id))
    |> maybe_filter_sample_payload(:ground_station_id, Keyword.get(opts, :ground_station_id))
    |> maybe_filter_sample_payload(:link_id, Keyword.get(opts, :link_id))
    |> order_samples(Keyword.get(opts, :order, :asc))
  end

  defp operational_observable_metric_events(organization_id, mission_id, opts) do
    event_opts = [
      source_record_kind: :operational_observable_snapshot,
      kind: :operational_observable_metric_sampled,
      from_occurred_at: from_time(opts),
      to_occurred_at: to_time(opts),
      order: Keyword.get(opts, :order, :asc),
      replay_run_id: Keyword.get(opts, :replay_run_id, :none),
      limit: Keyword.get(opts, :event_limit, 1_000)
    ]

    if is_binary(organization_id) do
      OperationalEvents.list_events(organization_id, mission_id, event_opts)
    else
      OperationalEvents.list_events(mission_id, event_opts)
    end
  end

  defp operational_observable_metric_sample(%Event{} = event) do
    %{
      observable_id: payload_value(event, :observable_id),
      mission_id: event.mission_id,
      organization_id: event.organization_id,
      resource_id: payload_value(event, :resource_id) || subject_id(event),
      scope_kind: payload_value(event, :scope_kind),
      transport_id: payload_value(event, :transport_id),
      spacecraft_id: payload_value(event, :spacecraft_id),
      contact_id: payload_value(event, :contact_id),
      scheduled_contact_id: payload_value(event, :scheduled_contact_id),
      realized_contact_id: payload_value(event, :realized_contact_id),
      source_endpoint_id: payload_value(event, :source_endpoint_id),
      ground_station_id: payload_value(event, :ground_station_id),
      link_id: payload_value(event, :link_id),
      link_assignment_id: payload_value(event, :link_id),
      adapter_key: payload_value(event, :adapter_key),
      value: payload_value(event, :value),
      unit: payload_value(event, :unit),
      downlink_bitrate: payload_value(event, :downlink_bitrate),
      downlink_bitrate_bps: payload_value(event, :downlink_bitrate_bps),
      uplink_bitrate: payload_value(event, :uplink_bitrate),
      uplink_bitrate_bps: payload_value(event, :uplink_bitrate_bps),
      bitrate: payload_value(event, :bitrate),
      snr_db: payload_value(event, :snr_db),
      snr: payload_value(event, :snr),
      signal_to_noise_ratio_db: payload_value(event, :signal_to_noise_ratio_db),
      eb_n0_db: payload_value(event, :eb_n0_db),
      ebn0_db: payload_value(event, :ebn0_db),
      energy_per_bit_to_noise_density_db:
        payload_value(event, :energy_per_bit_to_noise_density_db),
      symbol_rate_sps: payload_value(event, :symbol_rate_sps),
      symbol_rate: payload_value(event, :symbol_rate),
      symbols_per_second: payload_value(event, :symbols_per_second),
      doppler_hz: payload_value(event, :doppler_hz),
      doppler: payload_value(event, :doppler),
      frequency_offset_hz: payload_value(event, :frequency_offset_hz),
      carrier_frequency_offset_hz: payload_value(event, :carrier_frequency_offset_hz),
      observed_at: payload_datetime_value(event, :observed_at) || event.occurred_at,
      source_event_id: event.event_id,
      replay_run_id:
        causality_value(event, :replay_run_id) || payload_value(event, :replay_run_id)
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp maybe_filter_sample_payload(samples, _key, nil), do: samples

  defp maybe_filter_sample_payload(samples, key, values) when is_list(values) do
    normalized_values = Enum.map(values, &normalize_filter_value/1)

    Enum.filter(samples, fn sample ->
      normalized_sample_value =
        sample
        |> map_value(key)
        |> normalize_payload_filter_value()

      normalized_sample_value in normalized_values
    end)
  end

  defp maybe_filter_sample_payload(samples, key, value) do
    normalized_value = normalize_filter_value(value)

    Enum.filter(samples, fn sample ->
      sample
      |> map_value(key)
      |> normalize_payload_filter_value() == normalized_value
    end)
  end

  defp order_samples(samples, order) when order in [:desc, "desc"] do
    Enum.sort_by(samples, &sample_sort_key/1, :desc)
  end

  defp order_samples(samples, _order) do
    Enum.sort_by(samples, &sample_sort_key/1, :asc)
  end

  defp sample_sort_key(sample) do
    observed_at = sample_datetime_value(sample, :observed_at)
    source_event_id = map_value(sample, :source_event_id) || ""

    {DateTime.to_unix(observed_at, :microsecond), source_event_id}
  end

  defp sample_datetime_value(sample, key), do: datetime_value(map_value(sample, key))
end

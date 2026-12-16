defmodule Cadence.Workspace.SourceTelemetry.Value do
  @moduledoc """
  The value an operational observable event carries (#698): a metric's number and a state's name.

  Events carry the value as `value`, or, for older writers, under the observable's own field
  (`downlink_bitrate_bps`, `snr_db`, ...); a state is `normalized_state`, else `state`, else
  `connection_state`. Nothing here invents a value: an event with none reads as `nil`.
  """

  @metric_fields %{
    "comms.transport.downlink_bitrate" => ~w(downlink_bitrate_bps downlink_bitrate bitrate),
    "comms.transport.uplink_bitrate" => ~w(uplink_bitrate_bps uplink_bitrate bitrate),
    "link.snr_db" => ~w(snr_db snr signal_to_noise_ratio_db),
    "link.eb_n0_db" => ~w(eb_n0_db ebn0_db energy_per_bit_to_noise_density_db),
    "link.symbol_rate_sps" => ~w(symbol_rate_sps symbol_rate symbols_per_second),
    "link.doppler_hz" => ~w(doppler_hz doppler frequency_offset_hz carrier_frequency_offset_hz)
  }

  @spec metric(binary(), map()) :: number() | nil
  def metric(observable_id, payload) do
    ["value" | Map.get(@metric_fields, observable_id, [])]
    |> Enum.find_value(fn key -> number(payload[key]) end)
  end

  @spec state(map()) :: binary() | nil
  def state(payload) do
    Enum.find_value(~w(normalized_state state connection_state), fn key ->
      case payload[key] do
        value when is_binary(value) and value != "" -> value
        value when is_atom(value) and not is_nil(value) -> Atom.to_string(value)
        _none -> nil
      end
    end)
  end

  @doc """
  `%{at, value}` for a metric event, `%{at, state, not_recorded}` for a state event.
  """
  @spec latest(binary(), DateTime.t(), binary(), map(), map()) :: map()
  def latest("operational_observable_state_changed", at, _observable_id, payload, metadata),
    do: %{at: at, state: state(payload), not_recorded: not_recorded(metadata)}

  def latest(_metric_event, at, observable_id, payload, _metadata),
    do: %{at: at, value: metric(observable_id, payload)}

  @doc """
  How many state transitions the writer says it did not record before this event
  (`metadata.omitted`: `coalesced` folded into this write, `queue_full` and `write_failed` lost):
  the sum of the counts, `0` when it names none. Never negative, never invented.
  """
  @spec not_recorded(map() | nil) :: non_neg_integer()
  def not_recorded(%{"omitted" => %{} = omitted}) do
    omitted |> Map.values() |> Enum.filter(&(is_integer(&1) and &1 > 0)) |> Enum.sum()
  end

  def not_recorded(_metadata), do: 0

  defp number(value) when is_number(value), do: value
  defp number(_other), do: nil
end

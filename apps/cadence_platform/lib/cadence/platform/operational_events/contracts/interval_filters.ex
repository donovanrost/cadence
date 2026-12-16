defmodule Cadence.Platform.OperationalEvents.Contracts.IntervalFilters do
  @moduledoc """
  Filters and field readers shared by the operational interval projections.

  Payload maps come back from the store with string keys, so every reader here reads a key by atom
  or string.
  """

  alias Cadence.Platform.OperationalEvents.Contracts.EffectiveInterval
  alias Cadence.Platform.OperationalEvents.Contracts.Event

  def maybe_filter_subject_id(intervals, nil), do: intervals
  def maybe_filter_subject_id(intervals, ""), do: intervals

  def maybe_filter_subject_id(intervals, subject_id) when is_binary(subject_id) do
    Enum.filter(intervals, &(&1.subject_id == subject_id))
  end

  def maybe_filter_interval_payload(intervals, _key, nil), do: intervals

  def maybe_filter_interval_payload(intervals, key, values) when is_list(values) do
    normalized_values = Enum.map(values, &normalize_filter_value/1)

    Enum.filter(intervals, fn %EffectiveInterval{} = interval ->
      normalized_payload_value =
        interval.payload
        |> map_value(key)
        |> normalize_payload_filter_value()

      normalized_payload_value in normalized_values
    end)
  end

  def maybe_filter_interval_payload(intervals, key, value) do
    normalized_value = normalize_filter_value(value)

    Enum.filter(intervals, fn %EffectiveInterval{} = interval ->
      interval.payload
      |> map_value(key)
      |> normalize_payload_filter_value() == normalized_value
    end)
  end

  def maybe_filter_at(intervals, nil), do: intervals

  def maybe_filter_at(intervals, %DateTime{} = at) do
    Enum.filter(intervals, &EffectiveInterval.contains?(&1, at))
  end

  def order_intervals(intervals, order) when order in [:desc, "desc"] do
    Enum.sort_by(intervals, &interval_sort_key/1, :desc)
  end

  def order_intervals(intervals, _order) do
    Enum.sort_by(intervals, &interval_sort_key/1, :asc)
  end

  def interval_sort_key(%EffectiveInterval{} = interval) do
    {DateTime.to_unix(interval.starts_at, :microsecond), interval.interval_id}
  end

  def event_sort_key(%Event{} = event) do
    {DateTime.to_unix(event.occurred_at, :microsecond), event.event_id}
  end

  def from_time(opts), do: Keyword.get(opts, :from_time) || Keyword.get(opts, :from_occurred_at)
  def to_time(opts), do: Keyword.get(opts, :to_time) || Keyword.get(opts, :to_occurred_at)

  def payload_value(%Event{payload: payload}, key), do: map_value(payload, key)

  def current_value(%Event{current: current}, key), do: map_value(current, key)
  def causality_value(%Event{causality: causality}, key), do: map_value(causality, key)

  def subject_id(%Event{subject: %{id: id}}), do: id
  def subject_id(%Event{subject: %{"id" => id}}), do: id
  def subject_id(%Event{}), do: nil

  def map_value(map, key) when is_map(map) and is_atom(key) do
    case Map.fetch(map, key) do
      {:ok, value} -> value
      :error -> Map.get(map, Atom.to_string(key))
    end
  end

  def normalize_filter_value(value) when is_atom(value), do: Atom.to_string(value)
  def normalize_filter_value(value) when is_binary(value), do: value

  def normalize_payload_filter_value(value) when is_atom(value), do: Atom.to_string(value)
  def normalize_payload_filter_value(value), do: value

  def datetime_value(%DateTime{} = datetime), do: datetime

  def datetime_value(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> datetime
      {:error, _reason} -> nil
    end
  end

  def datetime_value(_value), do: nil

  def payload_datetime_value(%Event{payload: payload}, key),
    do: datetime_value(map_value(payload, key))
end

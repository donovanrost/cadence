defmodule Cadence.Workspace.OperationalIntervals.SourceBindings do
  @moduledoc """
  Effective intervals of source bindings, one per `source_binding_*` event, closed by the next event of the same binding.
  """

  import Cadence.Platform.OperationalEvents.Contracts.IntervalFilters

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.EffectiveInterval
  alias Cadence.Platform.OperationalEvents.Contracts.Event

  @spec source_binding_intervals(binary(), keyword()) :: [EffectiveInterval.t()]
  def source_binding_intervals(mission_id, opts \\ [])
      when is_binary(mission_id) and is_list(opts) do
    build_source_binding_intervals(nil, mission_id, opts)
  end

  @spec source_binding_intervals(binary(), binary(), keyword()) :: [EffectiveInterval.t()]
  def source_binding_intervals(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    build_source_binding_intervals(organization_id, mission_id, opts)
  end

  defp build_source_binding_intervals(organization_id, mission_id, opts) do
    organization_id
    |> source_binding_events(mission_id, opts)
    |> Enum.group_by(&source_binding_id/1)
    |> Enum.flat_map(fn {_binding_id, binding_events} ->
      binding_events
      |> Enum.sort_by(&event_sort_key/1)
      |> source_binding_events_to_intervals()
    end)
    |> maybe_filter_source_binding_id(
      Keyword.get(opts, :source_binding_id) || Keyword.get(opts, :binding_id)
    )
    |> maybe_filter_interval_payload(:logical_source, Keyword.get(opts, :logical_source))
    |> maybe_filter_interval_payload(:realm, Keyword.get(opts, :realm))
    |> maybe_filter_interval_payload(:data_source_id, Keyword.get(opts, :data_source_id))
    |> maybe_filter_at(Keyword.get(opts, :at))
    |> Enum.filter(&EffectiveInterval.overlaps?(&1, from_time(opts), to_time(opts)))
    |> order_intervals(Keyword.get(opts, :order, :asc))
  end

  defp source_binding_events(organization_id, mission_id, opts) do
    event_opts = [
      source_record_kind: :data_source_binding_event,
      order: :asc,
      limit: Keyword.get(opts, :event_limit, 1_000)
    ]

    if is_binary(organization_id) do
      OperationalEvents.list_events(organization_id, mission_id, event_opts)
    else
      OperationalEvents.list_events(mission_id, event_opts)
    end
  end

  defp source_binding_events_to_intervals(events) do
    events
    |> Enum.with_index()
    |> Enum.map(fn {%Event{} = event, index} ->
      next_event = Enum.at(events, index + 1)
      source_binding_interval(event, next_event)
    end)
  end

  defp source_binding_interval(%Event{} = event, next_event) do
    starts_at = event.effective_at || event.occurred_at
    ends_at = next_event && (next_event.effective_at || next_event.occurred_at)
    binding_id = payload_value(event, :binding_id) || subject_id(event)

    %EffectiveInterval{
      interval_id: "effective_interval:source_binding:#{event.event_id}",
      organization_id: event.organization_id,
      mission_id: event.mission_id,
      kind: :source_binding,
      subject_kind: :source_binding,
      subject_id: binding_id,
      starts_at: starts_at,
      ends_at: ends_at,
      source_event_id: event.event_id,
      superseded_by_event_id: next_event && next_event.event_id,
      payload: %{
        "binding_id" => binding_id,
        "event_type" => payload_value(event, :event_type),
        "binding_version" => payload_value(event, :binding_version),
        "status" => current_value(event, :status),
        "logical_source" => payload_value(event, :logical_source),
        "realm" => payload_value(event, :data_realm) || payload_value(event, :realm),
        "data_source_id" => payload_value(event, :data_source_id),
        "dataset" => payload_value(event, :dataset),
        "priority" => payload_value(event, :priority),
        "active_from" => payload_value(event, :active_from),
        "active_to" => payload_value(event, :active_to)
      },
      metadata: %{
        "source_record_kind" => causality_value(event, :source_record_kind),
        "source_record_id" => causality_value(event, :source_record_id)
      }
    }
  end

  defp maybe_filter_source_binding_id(intervals, nil), do: intervals
  defp maybe_filter_source_binding_id(intervals, ""), do: intervals

  defp maybe_filter_source_binding_id(intervals, binding_id) when is_binary(binding_id) do
    Enum.filter(intervals, &(&1.subject_id == binding_id))
  end

  defp source_binding_id(%Event{} = event),
    do: payload_value(event, :binding_id) || subject_id(event)
end

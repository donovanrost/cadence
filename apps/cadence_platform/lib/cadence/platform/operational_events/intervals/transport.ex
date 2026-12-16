defmodule Cadence.Platform.OperationalEvents.Intervals.Transport do
  @moduledoc """
  Effective intervals of transport execution, one per `transport_*` event, closed by the next event of the same capability instance.
  """

  import Cadence.Platform.OperationalEvents.Intervals.Filters

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Platform.OperationalEvents.Intervals.EffectiveInterval

  @spec transport_execution_intervals(binary(), keyword()) :: [EffectiveInterval.t()]
  def transport_execution_intervals(mission_id, opts \\ [])
      when is_binary(mission_id) and is_list(opts) do
    build_transport_execution_intervals(nil, mission_id, opts)
  end

  @spec transport_execution_intervals(binary(), binary(), keyword()) :: [EffectiveInterval.t()]
  def transport_execution_intervals(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    build_transport_execution_intervals(organization_id, mission_id, opts)
  end

  defp build_transport_execution_intervals(organization_id, mission_id, opts) do
    organization_id
    |> transport_capability_events(mission_id, opts)
    |> Enum.group_by(&transport_capability_id/1)
    |> Enum.flat_map(fn {_capability_instance_id, events} ->
      events
      |> Enum.sort_by(&event_sort_key/1)
      |> transport_capability_events_to_intervals()
    end)
    |> maybe_filter_subject_id(Keyword.get(opts, :capability_instance_id))
    |> maybe_filter_interval_payload(
      :contact_id,
      Keyword.get(opts, :contact_id) || Keyword.get(opts, :realized_contact_id)
    )
    |> maybe_filter_interval_payload(:path_id, Keyword.get(opts, :path_id))
    |> maybe_filter_interval_payload(:binding_set_id, Keyword.get(opts, :binding_set_id))
    |> maybe_filter_interval_payload(:activation_id, Keyword.get(opts, :activation_id))
    |> maybe_filter_interval_payload(:family_key, Keyword.get(opts, :family_key))
    |> maybe_filter_interval_payload(:event_kind, Keyword.get(opts, :event_kind))
    |> maybe_filter_interval_payload(:timer_key, Keyword.get(opts, :timer_key))
    |> maybe_filter_at(Keyword.get(opts, :at))
    |> Enum.filter(&EffectiveInterval.overlaps?(&1, from_time(opts), to_time(opts)))
    |> order_intervals(Keyword.get(opts, :order, :asc))
  end

  defp transport_capability_events(organization_id, mission_id, opts) do
    event_opts = [
      category: :comms,
      source_record_kind: :transport_capability_record,
      kind: [
        :transport_initialized,
        :transport_control_input_handled,
        :transport_event_handled,
        :transport_timer_handled
      ],
      order: :asc,
      replay_run_id: Keyword.get(opts, :replay_run_id, :none),
      limit: Keyword.get(opts, :event_limit, 1_000)
    ]

    if is_binary(organization_id) do
      OperationalEvents.list_events(organization_id, mission_id, event_opts)
    else
      OperationalEvents.list_events(mission_id, event_opts)
    end
  end

  defp transport_capability_events_to_intervals(events) do
    events
    |> Enum.with_index()
    |> Enum.map(fn {%Event{} = event, index} ->
      next_event = Enum.at(events, index + 1)
      transport_execution_interval(event, next_event)
    end)
  end

  defp transport_execution_interval(%Event{} = event, next_event) do
    starts_at = event.effective_at || event.occurred_at
    ends_at = next_event && (next_event.effective_at || next_event.occurred_at)
    capability_instance_id = transport_capability_id(event)

    %EffectiveInterval{
      interval_id: "effective_interval:transport_execution:#{event.event_id}",
      organization_id: event.organization_id,
      mission_id: event.mission_id,
      kind: :transport_execution,
      subject_kind: :transport,
      subject_id: capability_instance_id,
      starts_at: starts_at,
      ends_at: ends_at,
      source_event_id: event.event_id,
      superseded_by_event_id: next_event && next_event.event_id,
      payload: %{
        "transport_record_id" => payload_value(event, :transport_record_id),
        "contact_id" => payload_value(event, :contact_id),
        "realized_contact_id" => payload_value(event, :realized_contact_id),
        "path_id" => payload_value(event, :path_id),
        "capability_instance_id" => capability_instance_id,
        "binding_set_id" => payload_value(event, :binding_set_id),
        "binding_set_version" => payload_value(event, :binding_set_version),
        "activation_id" => payload_value(event, :activation_id),
        "family_key" => payload_value(event, :family_key),
        "partition_affinity" => payload_value(event, :partition_affinity),
        "partition_value" => payload_value(event, :partition_value),
        "event_kind" => payload_value(event, :event_kind),
        "timer_key" => payload_value(event, :timer_key),
        "emitted_record_kinds" => payload_value(event, :emitted_record_kinds),
        "emitted_record_count" => payload_value(event, :emitted_record_count),
        "action_request_count" => payload_value(event, :action_request_count),
        "replay_run_id" =>
          causality_value(event, :replay_run_id) || payload_value(event, :replay_run_id),
        "state_snapshot" => payload_value(event, :state_snapshot),
        "recorded_at" => payload_value(event, :recorded_at),
        "record_metadata" => payload_value(event, :record_metadata)
      },
      metadata: %{
        "source_record_kind" => causality_value(event, :source_record_kind),
        "source_record_id" => causality_value(event, :source_record_id),
        "replay_run_id" => causality_value(event, :replay_run_id),
        "event_kind" => event.kind
      }
    }
  end

  defp transport_capability_id(%Event{} = event),
    do: payload_value(event, :capability_instance_id) || subject_id(event)
end

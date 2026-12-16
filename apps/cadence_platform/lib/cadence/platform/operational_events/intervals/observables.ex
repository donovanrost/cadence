defmodule Cadence.Platform.OperationalEvents.Intervals.Observables do
  @moduledoc """
  Effective intervals of operational observables: a transport's or ground station's connection state, a
  link's RF lock and frame sync, and any other observable's state, one interval per
  `operational_observable_state_changed` event closed by the next of the same observable and resource.
  Metric samples are `Cadence.Platform.OperationalEvents.Intervals.ObservableMetrics`.
  """

  import Cadence.Platform.OperationalEvents.Intervals.Filters

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Platform.OperationalEvents.Intervals.EffectiveInterval

  @spec operational_observable_state_intervals(binary(), keyword()) :: [EffectiveInterval.t()]
  def operational_observable_state_intervals(mission_id, opts \\ [])
      when is_binary(mission_id) and is_list(opts) do
    build_operational_observable_state_intervals(nil, mission_id, opts)
  end

  @spec operational_observable_state_intervals(binary(), binary(), keyword()) :: [
          EffectiveInterval.t()
        ]
  def operational_observable_state_intervals(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    build_operational_observable_state_intervals(organization_id, mission_id, opts)
  end

  @spec connection_state_intervals(binary(), keyword()) :: [EffectiveInterval.t()]
  def connection_state_intervals(mission_id, opts \\ [])
      when is_binary(mission_id) and is_list(opts) do
    build_connection_state_intervals(nil, mission_id, opts)
  end

  @spec connection_state_intervals(binary(), binary(), keyword()) :: [EffectiveInterval.t()]
  def connection_state_intervals(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    build_connection_state_intervals(organization_id, mission_id, opts)
  end

  @spec link_rf_state_intervals(binary(), keyword()) :: [EffectiveInterval.t()]
  def link_rf_state_intervals(mission_id, opts \\ [])
      when is_binary(mission_id) and is_list(opts) do
    build_link_rf_state_intervals(nil, mission_id, opts)
  end

  @spec link_rf_state_intervals(binary(), binary(), keyword()) :: [EffectiveInterval.t()]
  def link_rf_state_intervals(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    build_link_rf_state_intervals(organization_id, mission_id, opts)
  end

  defp build_operational_observable_state_intervals(organization_id, mission_id, opts) do
    organization_id
    |> operational_observable_state_events(mission_id, opts)
    |> Enum.group_by(&operational_observable_state_key/1)
    |> Enum.flat_map(fn {_key, events} ->
      events
      |> Enum.sort_by(&event_sort_key/1)
      |> operational_observable_state_events_to_intervals()
    end)
    |> maybe_filter_interval_payload(:observable_id, Keyword.get(opts, :observable_id))
    |> maybe_filter_interval_payload(:resource_id, Keyword.get(opts, :resource_id))
    |> maybe_filter_interval_payload(:scope_kind, Keyword.get(opts, :scope_kind))
    |> maybe_filter_interval_payload(:transport_id, Keyword.get(opts, :transport_id))
    |> maybe_filter_interval_payload(:source_endpoint_id, Keyword.get(opts, :source_endpoint_id))
    |> maybe_filter_interval_payload(:ground_station_id, Keyword.get(opts, :ground_station_id))
    |> maybe_filter_interval_payload(:link_id, Keyword.get(opts, :link_id))
    |> maybe_filter_at(Keyword.get(opts, :at))
    |> Enum.filter(&EffectiveInterval.overlaps?(&1, from_time(opts), to_time(opts)))
    |> order_intervals(Keyword.get(opts, :order, :asc))
  end

  defp build_connection_state_intervals(organization_id, mission_id, opts) do
    organization_id
    |> connection_state_events(mission_id, opts)
    |> Enum.group_by(&operational_observable_state_key/1)
    |> Enum.flat_map(fn {_key, events} ->
      events
      |> Enum.sort_by(&event_sort_key/1)
      |> connection_state_events_to_intervals()
    end)
    |> maybe_filter_interval_payload(
      :connection_state_family,
      Keyword.get(opts, :connection_state_family)
    )
    |> maybe_filter_interval_payload(:observable_id, Keyword.get(opts, :observable_id))
    |> maybe_filter_interval_payload(:resource_id, Keyword.get(opts, :resource_id))
    |> maybe_filter_interval_payload(:scope_kind, Keyword.get(opts, :scope_kind))
    |> maybe_filter_interval_payload(:transport_id, Keyword.get(opts, :transport_id))
    |> maybe_filter_interval_payload(:source_endpoint_id, Keyword.get(opts, :source_endpoint_id))
    |> maybe_filter_interval_payload(:ground_station_id, Keyword.get(opts, :ground_station_id))
    |> maybe_filter_interval_payload(:link_id, Keyword.get(opts, :link_id))
    |> maybe_filter_interval_payload(:connection_state, Keyword.get(opts, :connection_state))
    |> maybe_filter_interval_payload(:normalized_state, Keyword.get(opts, :normalized_state))
    |> maybe_filter_at(Keyword.get(opts, :at))
    |> Enum.filter(&EffectiveInterval.overlaps?(&1, from_time(opts), to_time(opts)))
    |> order_intervals(Keyword.get(opts, :order, :asc))
  end

  defp build_link_rf_state_intervals(organization_id, mission_id, opts) do
    organization_id
    |> link_rf_state_events(mission_id, opts)
    |> Enum.group_by(&operational_observable_state_key/1)
    |> Enum.flat_map(fn {_key, events} ->
      events
      |> Enum.sort_by(&event_sort_key/1)
      |> link_rf_state_events_to_intervals()
    end)
    |> maybe_filter_interval_payload(:rf_state_family, Keyword.get(opts, :rf_state_family))
    |> maybe_filter_interval_payload(:observable_id, Keyword.get(opts, :observable_id))
    |> maybe_filter_interval_payload(:resource_id, Keyword.get(opts, :resource_id))
    |> maybe_filter_interval_payload(:scope_kind, Keyword.get(opts, :scope_kind))
    |> maybe_filter_interval_payload(:transport_id, Keyword.get(opts, :transport_id))
    |> maybe_filter_interval_payload(:source_endpoint_id, Keyword.get(opts, :source_endpoint_id))
    |> maybe_filter_interval_payload(:ground_station_id, Keyword.get(opts, :ground_station_id))
    |> maybe_filter_interval_payload(:link_id, Keyword.get(opts, :link_id))
    |> maybe_filter_interval_payload(:state, Keyword.get(opts, :state))
    |> maybe_filter_interval_payload(:normalized_state, Keyword.get(opts, :normalized_state))
    |> maybe_filter_at(Keyword.get(opts, :at))
    |> Enum.filter(&EffectiveInterval.overlaps?(&1, from_time(opts), to_time(opts)))
    |> order_intervals(Keyword.get(opts, :order, :asc))
  end

  defp operational_observable_state_events(organization_id, mission_id, opts) do
    event_opts = [
      source_record_kind: operational_observable_state_source_record_kinds(),
      kind: :operational_observable_state_changed,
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

  defp connection_state_events(organization_id, mission_id, opts) do
    event_opts = [
      source_record_kind: :connection_state_snapshot,
      kind: :operational_observable_state_changed,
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

  defp link_rf_state_events(organization_id, mission_id, opts) do
    event_opts = [
      source_record_kind: [:link_rf_lock_state_snapshot, :link_frame_sync_state_snapshot],
      kind: :operational_observable_state_changed,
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

  defp operational_observable_state_source_record_kinds do
    [
      :connection_state_snapshot,
      :link_rf_lock_state_snapshot,
      :link_frame_sync_state_snapshot,
      :operational_observable_snapshot
    ]
  end

  defp operational_observable_state_events_to_intervals(events) do
    events
    |> Enum.with_index()
    |> Enum.map(fn {%Event{} = event, index} ->
      next_event = Enum.at(events, index + 1)
      operational_observable_state_interval(event, next_event)
    end)
  end

  defp connection_state_events_to_intervals(events) do
    events
    |> Enum.with_index()
    |> Enum.map(fn {%Event{} = event, index} ->
      next_event = Enum.at(events, index + 1)
      connection_state_interval(event, next_event)
    end)
  end

  defp link_rf_state_events_to_intervals(events) do
    events
    |> Enum.with_index()
    |> Enum.map(fn {%Event{} = event, index} ->
      next_event = Enum.at(events, index + 1)
      link_rf_state_interval(event, next_event)
    end)
  end

  defp operational_observable_state_interval(%Event{} = event, next_event) do
    starts_at = event.effective_at || event.occurred_at
    ends_at = next_event && (next_event.effective_at || next_event.occurred_at)
    observable_id = payload_value(event, :observable_id)
    resource_id = payload_value(event, :resource_id) || subject_id(event)

    %EffectiveInterval{
      interval_id: "effective_interval:operational_observable_state:#{event.event_id}",
      organization_id: event.organization_id,
      mission_id: event.mission_id,
      kind: :operational_observable_state,
      subject_kind: subject_kind(event),
      subject_id: resource_id,
      starts_at: starts_at,
      ends_at: ends_at,
      source_event_id: event.event_id,
      superseded_by_event_id: next_event && next_event.event_id,
      payload: %{
        "observable_id" => observable_id,
        "resource_id" => resource_id,
        "scope_kind" => payload_value(event, :scope_kind),
        "transport_id" => payload_value(event, :transport_id),
        "source_endpoint_id" => payload_value(event, :source_endpoint_id),
        "ground_station_id" => payload_value(event, :ground_station_id),
        "link_id" => payload_value(event, :link_id),
        "adapter_key" => payload_value(event, :adapter_key),
        "connection_state" => payload_value(event, :connection_state),
        "state" => payload_value(event, :state),
        "normalized_state" => payload_value(event, :normalized_state),
        "observed_at" => payload_value(event, :observed_at),
        "replay_run_id" =>
          causality_value(event, :replay_run_id) || payload_value(event, :replay_run_id)
      },
      metadata: %{
        "source_record_kind" => causality_value(event, :source_record_kind),
        "source_record_id" => causality_value(event, :source_record_id),
        "replay_run_id" => causality_value(event, :replay_run_id),
        "event_kind" => event.kind
      }
    }
  end

  defp connection_state_interval(%Event{} = event, next_event) do
    starts_at = event.effective_at || event.occurred_at
    ends_at = next_event && (next_event.effective_at || next_event.occurred_at)
    observable_id = payload_value(event, :observable_id)
    resource_id = payload_value(event, :resource_id) || subject_id(event)
    interval_kind = connection_interval_kind(observable_id)

    %EffectiveInterval{
      interval_id: "effective_interval:#{interval_kind}:#{event.event_id}",
      organization_id: event.organization_id,
      mission_id: event.mission_id,
      kind: interval_kind,
      subject_kind: connection_subject_kind(observable_id),
      subject_id: resource_id,
      starts_at: starts_at,
      ends_at: ends_at,
      source_event_id: event.event_id,
      superseded_by_event_id: next_event && next_event.event_id,
      payload: connection_state_payload(event, observable_id, resource_id),
      metadata: %{
        "source_record_kind" => causality_value(event, :source_record_kind),
        "source_record_id" => causality_value(event, :source_record_id),
        "replay_run_id" => causality_value(event, :replay_run_id),
        "event_kind" => event.kind
      }
    }
  end

  defp connection_state_payload(%Event{} = event, observable_id, resource_id) do
    connection_state = payload_value(event, :connection_state)

    %{
      "observable_id" => observable_id,
      "resource_id" => resource_id,
      "scope_kind" => payload_value(event, :scope_kind),
      "transport_id" => payload_value(event, :transport_id),
      "spacecraft_id" => payload_value(event, :spacecraft_id),
      "contact_id" => payload_value(event, :contact_id),
      "scheduled_contact_id" => payload_value(event, :scheduled_contact_id),
      "realized_contact_id" => payload_value(event, :realized_contact_id),
      "source_endpoint_id" => payload_value(event, :source_endpoint_id),
      "ground_station_id" => payload_value(event, :ground_station_id),
      "link_id" => payload_value(event, :link_id),
      "adapter_key" => payload_value(event, :adapter_key),
      "connection_state_family" => connection_state_family(observable_id),
      "transport_connection_state" => transport_connection_state(observable_id, connection_state),
      "ground_station_connection_state" =>
        ground_station_connection_state(observable_id, connection_state),
      "connection_state" => connection_state,
      "state" => payload_value(event, :state),
      "normalized_state" => payload_value(event, :normalized_state),
      "observed_at" => payload_value(event, :observed_at),
      "replay_run_id" =>
        causality_value(event, :replay_run_id) || payload_value(event, :replay_run_id)
    }
  end

  defp connection_interval_kind("comms.transport.connection_state"),
    do: :transport_connection_state

  defp connection_interval_kind("ground.station.connection_state"),
    do: :ground_station_connection_state

  defp connection_subject_kind("comms.transport.connection_state"), do: :transport
  defp connection_subject_kind("ground.station.connection_state"), do: :ground_station

  defp connection_state_family("comms.transport.connection_state"), do: :transport
  defp connection_state_family("ground.station.connection_state"), do: :ground_station

  defp transport_connection_state("comms.transport.connection_state", state), do: state
  defp transport_connection_state(_observable_id, _state), do: nil

  defp ground_station_connection_state("ground.station.connection_state", state), do: state
  defp ground_station_connection_state(_observable_id, _state), do: nil

  defp link_rf_state_interval(%Event{} = event, next_event) do
    starts_at = event.effective_at || event.occurred_at
    ends_at = next_event && (next_event.effective_at || next_event.occurred_at)
    observable_id = payload_value(event, :observable_id)
    resource_id = payload_value(event, :resource_id) || subject_id(event)
    interval_kind = link_rf_interval_kind(observable_id)

    %EffectiveInterval{
      interval_id: "effective_interval:#{interval_kind}:#{event.event_id}",
      organization_id: event.organization_id,
      mission_id: event.mission_id,
      kind: interval_kind,
      subject_kind: :link,
      subject_id: resource_id,
      starts_at: starts_at,
      ends_at: ends_at,
      source_event_id: event.event_id,
      superseded_by_event_id: next_event && next_event.event_id,
      payload: link_rf_state_payload(event, observable_id, resource_id),
      metadata: %{
        "source_record_kind" => causality_value(event, :source_record_kind),
        "source_record_id" => causality_value(event, :source_record_id),
        "replay_run_id" => causality_value(event, :replay_run_id),
        "event_kind" => event.kind
      }
    }
  end

  defp link_rf_state_payload(%Event{} = event, observable_id, resource_id) do
    state = payload_value(event, :state)

    %{
      "observable_id" => observable_id,
      "resource_id" => resource_id,
      "scope_kind" => payload_value(event, :scope_kind),
      "transport_id" => payload_value(event, :transport_id),
      "source_endpoint_id" => payload_value(event, :source_endpoint_id),
      "ground_station_id" => payload_value(event, :ground_station_id),
      "link_id" => payload_value(event, :link_id),
      "adapter_key" => payload_value(event, :adapter_key),
      "rf_state_family" => link_rf_state_family(observable_id),
      "rf_lock_state" => rf_lock_state(observable_id, state),
      "frame_sync_state" => frame_sync_state(observable_id, state),
      "state" => state,
      "normalized_state" => payload_value(event, :normalized_state),
      "observed_at" => payload_value(event, :observed_at),
      "replay_run_id" =>
        causality_value(event, :replay_run_id) || payload_value(event, :replay_run_id)
    }
  end

  defp link_rf_interval_kind("link.rf_lock_state"), do: :link_rf_lock_state
  defp link_rf_interval_kind("link.frame_sync_state"), do: :link_frame_sync_state

  defp link_rf_state_family("link.rf_lock_state"), do: :rf_lock
  defp link_rf_state_family("link.frame_sync_state"), do: :frame_sync

  defp rf_lock_state("link.rf_lock_state", state), do: state
  defp rf_lock_state(_observable_id, _state), do: nil

  defp frame_sync_state("link.frame_sync_state", state), do: state
  defp frame_sync_state(_observable_id, _state), do: nil

  defp operational_observable_state_key(%Event{} = event) do
    {
      payload_value(event, :observable_id),
      payload_value(event, :resource_id) || subject_id(event)
    }
  end

  defp subject_kind(%Event{subject: %{kind: kind}}), do: kind
  defp subject_kind(%Event{subject: %{"kind" => kind}}), do: kind
  defp subject_kind(%Event{}), do: nil
end

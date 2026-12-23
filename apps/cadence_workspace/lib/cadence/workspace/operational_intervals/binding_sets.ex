defmodule Cadence.Workspace.OperationalIntervals.BindingSets do
  @moduledoc """
  Effective intervals of binding-set activations, and the application bindings each one carries.

  A binding-set interval opens at a `binding_set_activated` event (written by activations) and closes
  at the next one; an application binding interval expands a binding set's rules, read from
  governance, over the same span. A read that names one source endpoint (`source_endpoint_ref:`)
  expands only that endpoint's slice of each set (`Governance.fetch_binding_set_for_endpoint/5`), not
  the whole set (QA-3401).
  """

  import Cadence.Platform.OperationalEvents.Contracts.IntervalFilters

  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet, CapabilityInstance}
  alias Cadence.Fleet.Governance
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.EffectiveInterval
  alias Cadence.Platform.OperationalEvents.Contracts.Event

  @spec binding_set_intervals(binary(), keyword()) :: [EffectiveInterval.t()]
  def binding_set_intervals(mission_id, opts \\ [])
      when is_binary(mission_id) and is_list(opts) do
    build_binding_set_intervals(nil, mission_id, opts)
  end

  @spec binding_set_intervals(binary(), binary(), keyword()) :: [EffectiveInterval.t()]
  def binding_set_intervals(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    build_binding_set_intervals(organization_id, mission_id, opts)
  end

  @spec application_binding_intervals(binary(), keyword()) :: [EffectiveInterval.t()]
  def application_binding_intervals(mission_id, opts \\ [])
      when is_binary(mission_id) and is_list(opts) do
    build_application_binding_intervals(nil, mission_id, opts)
  end

  @spec application_binding_intervals(binary(), binary(), keyword()) :: [EffectiveInterval.t()]
  def application_binding_intervals(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    build_application_binding_intervals(organization_id, mission_id, opts)
  end

  defp build_binding_set_intervals(organization_id, mission_id, opts) do
    events =
      binding_set_events(organization_id, mission_id, Keyword.get(opts, :event_limit, 1_000))

    events
    |> Enum.with_index()
    |> Enum.map(fn {%Event{} = event, index} ->
      next_event = Enum.at(events, index + 1)
      binding_set_interval(event, next_event)
    end)
    |> maybe_filter_binding_set_id(Keyword.get(opts, :binding_set_id))
    |> maybe_filter_at(Keyword.get(opts, :at))
    |> Enum.filter(&EffectiveInterval.overlaps?(&1, from_time(opts), to_time(opts)))
    |> order_intervals(Keyword.get(opts, :order, :asc))
  end

  defp build_application_binding_intervals(organization_id, mission_id, opts) do
    endpoint = Keyword.get(opts, :source_endpoint_ref)

    organization_id
    |> build_binding_set_intervals(mission_id, opts)
    |> Enum.flat_map(
      &application_binding_intervals_for_binding_set(organization_id, &1, endpoint)
    )
    |> maybe_filter_subject_id(Keyword.get(opts, :binding_rule_id))
    |> maybe_filter_interval_payload(
      :capability_instance_id,
      Keyword.get(opts, :capability_instance_id)
    )
    |> maybe_filter_interval_payload(:application_key, Keyword.get(opts, :application_key))
    |> maybe_filter_interval_payload(:target_scope, Keyword.get(opts, :target_scope))
    |> maybe_filter_interval_payload(
      :source_endpoint_ref,
      Keyword.get(opts, :source_endpoint_ref)
    )
    |> maybe_filter_at(Keyword.get(opts, :at))
    |> order_intervals(Keyword.get(opts, :order, :asc))
  end

  defp application_binding_intervals_for_binding_set(
         organization_id,
         %EffectiveInterval{} = binding_set_interval,
         endpoint
       ) do
    binding_set_id = map_value(binding_set_interval.payload, :binding_set_id)
    version = map_value(binding_set_interval.payload, :binding_set_version)

    case fetch_binding_set(
           organization_id,
           binding_set_interval.mission_id,
           binding_set_id,
           version,
           endpoint
         ) do
      {:ok, %BindingSet{} = binding_set} ->
        Enum.map(binding_set.rules, fn %BindingRule{} = rule ->
          application_binding_interval(binding_set_interval, binding_set, rule)
        end)

      {:error, _reason} ->
        []
    end
  end

  defp fetch_binding_set(organization_id, mission_id, binding_set_id, version, endpoint)
       when is_binary(organization_id) and is_binary(endpoint) and endpoint != "" do
    Governance.fetch_binding_set_for_endpoint(
      organization_id,
      mission_id,
      binding_set_id,
      version,
      endpoint
    )
  end

  defp fetch_binding_set(organization_id, mission_id, binding_set_id, version, _all)
       when is_binary(organization_id) do
    Governance.fetch_binding_set(organization_id, mission_id, binding_set_id, version)
  end

  defp fetch_binding_set(_organization_id, mission_id, binding_set_id, version, _all) do
    Governance.fetch_binding_set(mission_id, binding_set_id, version)
  end

  defp binding_set_interval(%Event{} = event, next_event) do
    starts_at = event.effective_at || event.occurred_at
    ends_at = next_event && (next_event.effective_at || next_event.occurred_at)
    binding_set_id = payload_value(event, :binding_set_id) || subject_id(event)

    %EffectiveInterval{
      interval_id: "effective_interval:binding_set:#{event.event_id}",
      organization_id: event.organization_id,
      mission_id: event.mission_id,
      kind: :binding_set,
      subject_kind: :binding_set,
      subject_id: binding_set_id,
      starts_at: starts_at,
      ends_at: ends_at,
      source_event_id: event.event_id,
      superseded_by_event_id: next_event && next_event.event_id,
      payload: %{
        "binding_set_id" => binding_set_id,
        "binding_set_version" => payload_value(event, :binding_set_version),
        "activation_id" => payload_value(event, :activation_id)
      },
      metadata: %{
        "source_record_kind" => causality_value(event, :source_record_kind),
        "source_record_id" => causality_value(event, :source_record_id)
      }
    }
  end

  defp application_binding_interval(
         %EffectiveInterval{} = binding_set_interval,
         %BindingSet{} = binding_set,
         %BindingRule{} = rule
       ) do
    capability_instance = capability_instance_for_rule(binding_set, rule)
    application_key = application_key(rule, capability_instance)
    target_scope = BindingRule.target_scope(rule)
    source_endpoint_ref = BindingRule.source_endpoint_ref(rule)

    %EffectiveInterval{
      interval_id:
        "effective_interval:application_binding:#{binding_set_interval.source_event_id}:#{rule.binding_rule_id}",
      organization_id: binding_set_interval.organization_id,
      mission_id: binding_set_interval.mission_id,
      kind: :application_binding,
      subject_kind: :application_binding,
      subject_id: rule.binding_rule_id,
      starts_at: binding_set_interval.starts_at,
      ends_at: binding_set_interval.ends_at,
      source_event_id: binding_set_interval.source_event_id,
      superseded_by_event_id: binding_set_interval.superseded_by_event_id,
      payload: %{
        "binding_set_id" => binding_set.binding_set_id,
        "binding_set_version" => binding_set.version,
        "binding_rule_id" => rule.binding_rule_id,
        "capability_instance_id" => BindingRule.capability_instance_id(rule),
        "application_key" => application_key,
        "target_scope" => target_scope,
        "source_endpoint_ref" => source_endpoint_ref,
        "packet_kind" => BindingRule.packet_kind(rule),
        "apid" => BindingRule.apid(rule),
        "priority" => rule.priority,
        "fanout_mode" => rule.fanout_mode,
        "capability_lifecycle_state" => capability_lifecycle_state(capability_instance)
      },
      metadata: %{
        "binding_set_interval_id" => binding_set_interval.interval_id,
        "binding_set_source_event_id" => binding_set_interval.source_event_id,
        "binding_set_superseded_by_event_id" => binding_set_interval.superseded_by_event_id
      }
    }
  end

  defp capability_instance_for_rule(%BindingSet{} = binding_set, %BindingRule{} = rule) do
    case BindingSet.fetch_capability_instance(
           binding_set,
           BindingRule.capability_instance_id(rule)
         ) do
      {:ok, %CapabilityInstance{} = capability_instance} -> capability_instance
      :error -> nil
    end
  end

  defp application_key(%BindingRule{} = rule, %CapabilityInstance{family_key: family_key}),
    do: family_key || rule.handler_key

  defp application_key(%BindingRule{} = rule, nil), do: rule.handler_key

  defp capability_lifecycle_state(%CapabilityInstance{lifecycle_state: lifecycle_state}),
    do: lifecycle_state

  defp capability_lifecycle_state(nil), do: nil

  defp maybe_filter_binding_set_id(intervals, nil), do: intervals
  defp maybe_filter_binding_set_id(intervals, ""), do: intervals

  defp maybe_filter_binding_set_id(intervals, binding_set_id) when is_binary(binding_set_id) do
    Enum.filter(intervals, &(&1.subject_id == binding_set_id))
  end

  # Activation metadata can contain an entire constellation's compiled model; the interval
  # projection only needs the envelope and the small activation payload.
  defp binding_set_events(organization_id, mission_id, limit) do
    opts = [kind: [:binding_set_activated], order: :asc, limit: limit, select: :envelope]

    if is_binary(organization_id) do
      OperationalEvents.list_events(organization_id, mission_id, opts)
    else
      OperationalEvents.list_events(mission_id, opts)
    end
  end
end

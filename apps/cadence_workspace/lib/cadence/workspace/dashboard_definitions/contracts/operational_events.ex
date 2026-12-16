defmodule Cadence.Workspace.DashboardDefinitions.Contracts.OperationalEvents do
  @moduledoc """
  Operational events of dashboards (the operational event vocabulary of this feature): the dashboard
  lifecycle events built from a `Dashboards.LifecycleEvent`, and the source capability posture a
  dashboard's source execution records once per resolve (`source_capability_*`, built from its
  attributes). `dashboard_config_changed` and `dashboard_limit_selected_clock` are written by
  `Dashboards.ConfigAudit` and `Dashboards.LimitSelectedClockAudit` through `Event.new/1` and registered
  here.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  import Cadence.Platform.OperationalEvents.Contracts.Fields

  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Workspace.DashboardDefinitions.Contracts.LifecycleEvent

  @impl true
  def kinds do
    Enum.map(
      [
        :dashboard_archived,
        :dashboard_config_changed,
        :dashboard_comparison_review_requested,
        :dashboard_comparison_review_resolved,
        :dashboard_health_snapshot_captured,
        :dashboard_limit_selected_clock,
        :dashboard_publish_readiness_checked,
        :dashboard_published,
        :dashboard_restored,
        :dashboard_reverted
      ],
      &%{kind: &1, retention: :kept}
    ) ++
      Enum.map(
        [
          :source_capability_fallback,
          :source_capability_native,
          :source_capability_unknown,
          :source_capability_unsupported
        ],
        &%{kind: &1, retention: :capability}
      )
  end

  @impl true
  def retention_classes, do: [%{name: :capability, floor_window?: true}]

  @impl true
  def subject_kinds, do: [:dashboard, :telemetry_point, :data_source, :source_binding]

  @impl true
  def source_record_kinds,
    do: [:dashboard_config_change, :dashboard_lifecycle_event, :source_capability_posture]

  def from_dashboard_lifecycle_event(%LifecycleEvent{} = lifecycle_event) do
    Event.new(%{
      event_id:
        "operational_event:dashboard_lifecycle_event:#{lifecycle_event.dashboard_lifecycle_event_id}",
      organization_id: lifecycle_event.organization_id,
      mission_id: lifecycle_event.mission_id,
      occurred_at: lifecycle_event.occurred_at,
      recorded_at: lifecycle_event.occurred_at,
      effective_at: lifecycle_event.occurred_at,
      category: :dashboard,
      kind: dashboard_lifecycle_kind(lifecycle_event.event_type),
      severity: :info,
      actor: dashboard_lifecycle_actor(lifecycle_event.actor_id),
      subject: %{kind: :dashboard, id: lifecycle_event.dashboard_id},
      causality: %{
        correlation_id: lifecycle_event.dashboard_id,
        source_record_kind: :dashboard_lifecycle_event,
        source_record_id: lifecycle_event.dashboard_lifecycle_event_id
      },
      payload: %{
        dashboard_lifecycle_event_id: lifecycle_event.dashboard_lifecycle_event_id,
        dashboard_id: lifecycle_event.dashboard_id,
        event_type: lifecycle_event.event_type,
        dashboard_version: lifecycle_event.dashboard_version,
        lifecycle_payload: lifecycle_event.payload
      },
      previous: %{
        lifecycle_state: lifecycle_event.previous_lifecycle_state,
        published_version: lifecycle_event.previous_published_version
      },
      current: %{
        lifecycle_state: lifecycle_event.current_lifecycle_state,
        published_version: lifecycle_event.current_published_version,
        dashboard_version: lifecycle_event.dashboard_version
      },
      metadata: lifecycle_event.payload
    })
  end

  defp dashboard_lifecycle_kind(:published), do: :dashboard_published
  defp dashboard_lifecycle_kind(:archived), do: :dashboard_archived
  defp dashboard_lifecycle_kind(:restored), do: :dashboard_restored
  defp dashboard_lifecycle_kind(:reverted), do: :dashboard_reverted

  defp dashboard_lifecycle_kind(:comparison_review_requested),
    do: :dashboard_comparison_review_requested

  defp dashboard_lifecycle_kind(:comparison_review_resolved),
    do: :dashboard_comparison_review_resolved

  defp dashboard_lifecycle_kind(:health_snapshot_captured),
    do: :dashboard_health_snapshot_captured

  defp dashboard_lifecycle_kind(:publish_readiness_checked),
    do: :dashboard_publish_readiness_checked

  defp dashboard_lifecycle_actor(actor_id) when is_binary(actor_id) and actor_id != "",
    do: %{kind: :user, id: actor_id}

  defp dashboard_lifecycle_actor(_actor_id), do: %{kind: :system}

  def from_source_capability_posture(attrs) when is_map(attrs) do
    occurred_at = source_capability_posture_occurred_at(attrs)
    posture_id = source_capability_posture_id(attrs)
    payload = source_capability_posture_payload(attrs, posture_id, occurred_at)
    scope = source_capability_posture_scope(payload)
    status = Map.fetch!(payload, :status)

    Event.new(%{
      event_id:
        scoped_event_id(
          :source_capability_posture,
          posture_id,
          Map.get(payload, :replay_run_id)
        ),
      organization_id: Map.get(attrs, :organization_id, Map.get(attrs, "organization_id")),
      mission_id: fetch_required(attrs, :mission_id),
      occurred_at: occurred_at,
      recorded_at: Map.get(attrs, :recorded_at, Map.get(attrs, "recorded_at", occurred_at)),
      effective_at: occurred_at,
      category: :data_source,
      kind: source_capability_posture_kind(status),
      severity: source_capability_posture_severity(status),
      actor: Map.get(attrs, :actor, Map.get(attrs, "actor", %{kind: :system})),
      subject: source_capability_posture_subject(payload),
      scope: scope,
      causality:
        %{
          correlation_id: source_capability_posture_correlation_id(payload),
          source_record_kind: :source_capability_posture,
          source_record_id: posture_id,
          replay_run_id: Map.get(payload, :replay_run_id)
        }
        |> compact(),
      payload: payload,
      current: source_capability_posture_current(payload),
      metadata: Map.get(attrs, :metadata, Map.get(attrs, "metadata", %{}))
    })
  end

  defp source_capability_posture_id(attrs) do
    Map.get(attrs, :source_capability_posture_id, Map.get(attrs, "source_capability_posture_id")) ||
      Map.get(attrs, :posture_id, Map.get(attrs, "posture_id")) ||
      [
        Map.get(attrs, :dashboard_id, Map.get(attrs, "dashboard_id")),
        Map.get(attrs, :resolve_id, Map.get(attrs, "resolve_id")),
        Map.get(attrs, :source_request_id, Map.get(attrs, "source_request_id"))
      ]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join(":")
      |> text_value!()
  end

  defp source_capability_posture_occurred_at(attrs) do
    Map.get(attrs, :observed_at) ||
      Map.get(attrs, "observed_at") ||
      Map.get(attrs, :occurred_at) ||
      Map.get(attrs, "occurred_at") ||
      raise KeyError, key: :occurred_at, term: attrs
  end

  defp source_capability_posture_payload(attrs, posture_id, occurred_at) do
    posture = Map.get(attrs, :capability_posture, Map.get(attrs, "capability_posture", %{}))
    posture_status = source_capability_posture_value(posture, :status)

    %{
      source_capability_posture_id: posture_id,
      dashboard_id: Map.get(attrs, :dashboard_id, Map.get(attrs, "dashboard_id")),
      dashboard_version: Map.get(attrs, :dashboard_version, Map.get(attrs, "dashboard_version")),
      resolve_id: Map.get(attrs, :resolve_id, Map.get(attrs, "resolve_id")),
      source_request_id: Map.get(attrs, :source_request_id, Map.get(attrs, "source_request_id")),
      logical_source: Map.get(attrs, :logical_source, Map.get(attrs, "logical_source")),
      data_source_id: Map.get(attrs, :data_source_id, Map.get(attrs, "data_source_id")),
      source_binding_id: Map.get(attrs, :source_binding_id, Map.get(attrs, "source_binding_id")),
      realm: Map.get(attrs, :realm, Map.get(attrs, "realm")),
      dataset: Map.get(attrs, :dataset, Map.get(attrs, "dataset")),
      replay_run_id: Map.get(attrs, :replay_run_id, Map.get(attrs, "replay_run_id")),
      status: Map.get(attrs, :status, Map.get(attrs, "status", posture_status)),
      requested_sampling:
        Map.get(
          attrs,
          :requested_sampling,
          Map.get(
            attrs,
            "requested_sampling",
            source_capability_posture_value(posture, :requested_sampling)
          )
        ),
      supported_sampling:
        Map.get(
          attrs,
          :supported_sampling,
          Map.get(
            attrs,
            "supported_sampling",
            source_capability_posture_value(posture, :supported_sampling)
          )
        ),
      requested_products:
        Map.get(
          attrs,
          :requested_products,
          Map.get(
            attrs,
            "requested_products",
            source_capability_posture_value(posture, :requested_products)
          )
        ),
      supported_products:
        Map.get(
          attrs,
          :supported_products,
          Map.get(
            attrs,
            "supported_products",
            source_capability_posture_value(posture, :supported_products)
          )
        ),
      requested_time_axis:
        Map.get(
          attrs,
          :requested_time_axis,
          Map.get(
            attrs,
            "requested_time_axis",
            source_capability_posture_value(posture, :requested_time_axis)
          )
        ),
      executed_time_axis:
        Map.get(
          attrs,
          :executed_time_axis,
          Map.get(
            attrs,
            "executed_time_axis",
            source_capability_posture_value(posture, :executed_time_axis)
          )
        ),
      supported_time_axes:
        Map.get(
          attrs,
          :supported_time_axes,
          Map.get(
            attrs,
            "supported_time_axes",
            source_capability_posture_value(posture, :supported_time_axes)
          )
        ),
      fallbacks:
        Map.get(
          attrs,
          :fallbacks,
          Map.get(attrs, "fallbacks", source_capability_posture_value(posture, :fallbacks))
        ),
      unsupported:
        Map.get(
          attrs,
          :unsupported,
          Map.get(attrs, "unsupported", source_capability_posture_value(posture, :unsupported))
        ),
      source_execution_status:
        Map.get(attrs, :source_execution_status, Map.get(attrs, "source_execution_status")),
      source_execution_cache_status:
        Map.get(
          attrs,
          :source_execution_cache_status,
          Map.get(attrs, "source_execution_cache_status")
        ),
      source_execution_operator_action:
        Map.get(
          attrs,
          :source_execution_operator_action,
          Map.get(attrs, "source_execution_operator_action")
        ),
      source_execution_runtime_action:
        Map.get(
          attrs,
          :source_execution_runtime_action,
          Map.get(attrs, "source_execution_runtime_action")
        ),
      source_execution_warning_codes:
        Map.get(
          attrs,
          :source_execution_warning_codes,
          Map.get(attrs, "source_execution_warning_codes")
        ),
      observed_at: occurred_at
    }
    |> compact()
  end

  defp source_capability_posture_value(map, key) when is_map(map) and is_atom(key) do
    Map.get(map, key, Map.get(map, Atom.to_string(key)))
  end

  defp source_capability_posture_value(_map, _key), do: nil

  defp source_capability_posture_scope(payload) do
    %{
      logical_source: Map.get(payload, :logical_source),
      data_source_id: Map.get(payload, :data_source_id),
      source_binding_id: Map.get(payload, :source_binding_id),
      data_realm: Map.get(payload, :realm),
      replay_run_id: Map.get(payload, :replay_run_id),
      dataset: Map.get(payload, :dataset),
      dashboard_id: Map.get(payload, :dashboard_id),
      source_request_id: Map.get(payload, :source_request_id)
    }
    |> compact()
  end

  defp source_capability_posture_current(payload) do
    %{
      capability_status: Map.get(payload, :status),
      requested_sampling: Map.get(payload, :requested_sampling),
      supported_sampling: Map.get(payload, :supported_sampling),
      requested_products: Map.get(payload, :requested_products),
      supported_products: Map.get(payload, :supported_products),
      requested_time_axis: Map.get(payload, :requested_time_axis),
      executed_time_axis: Map.get(payload, :executed_time_axis),
      supported_time_axes: Map.get(payload, :supported_time_axes),
      fallbacks: Map.get(payload, :fallbacks),
      unsupported: Map.get(payload, :unsupported)
    }
    |> compact()
  end

  defp source_capability_posture_subject(%{data_source_id: data_source_id})
       when data_source_id not in [nil, ""],
       do: %{kind: :data_source, id: data_source_id}

  defp source_capability_posture_subject(%{source_binding_id: source_binding_id})
       when source_binding_id not in [nil, ""],
       do: %{kind: :source_binding, id: source_binding_id}

  defp source_capability_posture_subject(%{dashboard_id: dashboard_id})
       when dashboard_id not in [nil, ""],
       do: %{kind: :dashboard, id: dashboard_id}

  defp source_capability_posture_subject(_payload), do: nil

  defp source_capability_posture_correlation_id(payload) do
    Map.get(payload, :resolve_id) ||
      [
        Map.get(payload, :dashboard_id),
        Map.get(payload, :source_request_id)
      ]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join(":")
      |> case do
        "" -> Map.get(payload, :source_capability_posture_id)
        correlation_id -> correlation_id
      end
  end

  defp source_capability_posture_kind(:native), do: :source_capability_native
  defp source_capability_posture_kind("native"), do: :source_capability_native
  defp source_capability_posture_kind(:fallback), do: :source_capability_fallback
  defp source_capability_posture_kind("fallback"), do: :source_capability_fallback
  defp source_capability_posture_kind(:unsupported), do: :source_capability_unsupported
  defp source_capability_posture_kind("unsupported"), do: :source_capability_unsupported
  defp source_capability_posture_kind(_status), do: :source_capability_unknown

  defp source_capability_posture_severity(:native), do: :info
  defp source_capability_posture_severity("native"), do: :info
  defp source_capability_posture_severity(:fallback), do: :warning
  defp source_capability_posture_severity("fallback"), do: :warning
  defp source_capability_posture_severity(:unsupported), do: :error
  defp source_capability_posture_severity("unsupported"), do: :error
  defp source_capability_posture_severity(_status), do: :warning
end

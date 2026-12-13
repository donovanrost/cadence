defmodule Cadence.Platform.Architecture.LegacyContext do
  @moduledoc """
  The pre-ADR-025 bounded-context matrix (`docs/architecture/context-dependency-policy.md`),
  kept unchanged until Z1 and applied only between files that have not moved.

  It is path-keyed, so a moved file no longer matches any entry and leaves the matrix: the
  namespace feature segment replaces the context. Findings here are never baselined. Z1
  deletes this module.
  """

  # The ledgers below name two paths that the namespace classifier no longer knows.
  @host_adapter_paths MapSet.new([
                        "lib/cadence/control/data_source_writes.ex",
                        "lib/cadence/control/platform_bindings.ex"
                      ])

  @public_composition_values MapSet.new([
                               "lib/cadence/management/applications/settings_provider.ex",
                               "lib/cadence/management/applications/settings_section_definition.ex",
                               "lib/cadence/management/applications/registry.ex",
                               "lib/cadence/extension_catalog.ex",
                               "lib/cadence/control/process_namespace.ex",
                               "lib/cadence/data/process_namespace.ex"
                             ])

  @contexts [
    :identity,
    :catalog,
    :configuration,
    :comms,
    :ground_networks,
    :contact_planning,
    :contacts,
    :commanding,
    :runtime,
    :telemetry,
    :data_sources,
    :dashboards,
    :read_models,
    :platform
  ]

  @file_context_overrides %{
    "lib/cadence/management/settings.ex" => :composition,
    "lib/cadence/management/settings/console_settings.ex" => :composition,
    "lib/cadence/management/settings/history.ex" => :composition,
    "lib/cadence/management/settings/approval_access.ex" => :composition,
    "lib/cadence/management/provider_account_directory.ex" => :composition,
    "lib/cadence/management/provider_account_history.ex" => :composition,
    "lib/cadence/management/provider_account_writes.ex" => :composition,
    "lib/cadence/management/settings/configuration_section.ex" => :composition,
    "lib/cadence/management/settings/pass_review_section.ex" => :composition,
    "lib/cadence/control/spacecraft_configuration.ex" => :catalog,
    "lib/cadence/control/model_promotion/spacecraft_bindings.ex" => :catalog,
    "lib/cadence/reads/mission_models/active_basis.ex" => :adapter,
    "lib/cadence/control/contact_planning/fleet_run_actions.ex" => :contacts,
    "lib/cadence/control/contact_planning/fleet_run_repairs.ex" => :contacts,
    "lib/cadence/control/missions.ex" => :composition,
    "lib/cadence/control/configuration.ex" => :composition,
    "lib/cadence/control/configuration/rollback.ex" => :composition,
    "lib/cadence/control/configuration/generation.ex" => :composition,
    "lib/cadence/control/configuration/selections.ex" => :composition,
    "lib/cadence/control/model_promotion/withdrawal.ex" => :composition,
    # P3 M1 (#451): records an authored version from an applied set (configuration + model).
    "lib/cadence/control/configuration/authored_versions.ex" => :composition,
    # P3 M2 (#451): a monitoring apply's generation (configuration, model, activations).
    "lib/cadence/control/configuration/monitoring_generation.ex" => :composition,
    # P3 M2 (#451): the monitoring lane's limits and alarm rules kind.
    "lib/cadence/control/configuration/monitoring_policy_kind.ex" => :composition,
    "lib/cadence/control/model_promotion/withdrawn_pins.ex" => :composition,
    "lib/cadence/control/scid_routes.ex" => :composition,
    "lib/cadence/control/configuration/switches.ex" => :composition,
    "lib/cadence/control/configuration/apids.ex" => :composition,
    "lib/cadence/control/configuration/limit_definition_kind.ex" => :composition,
    "lib/cadence/control/contact_planning/plan_confirmation.ex" => :composition,
    "lib/cadence/control/commanding/encoding_preview.ex" => :composition,
    "lib/cadence/control/commanding/brief.ex" => :composition,
    "lib/cadence/management/contact_planning/plan_resubmission.ex" => :composition,
    "lib/cadence/control/contact_planning/plan_approval.ex" => :composition,
    "lib/cadence/management/contact_planning/skipped_passes.ex" => :composition,
    "lib/cadence/control/contact_planning/scheduling.ex" => :composition,
    "lib/cadence/management/contact_planning/planning_policy.ex" => :composition,
    "lib/cadence/management/contact_planning/planning_templates.ex" => :composition,
    "lib/cadence/management/contact_planning/planning_grants.ex" => :composition,
    "lib/cadence/management/contact_planning/planning_grant_decisions.ex" => :composition,
    "lib/cadence/control/activation_requests.ex" => :composition,
    "lib/cadence/control/activation_requests/configuration_changes.ex" => :composition,
    "lib/cadence/control/activation_requests/refusals.ex" => :composition,
    "lib/cadence/control/activation_requests/rows.ex" => :composition,
    "lib/cadence/management/contact_planning/planning_operations.ex" => :composition,
    "lib/cadence/control/configuration/spacecraft_ops.ex" => :composition,
    "lib/cadence/management/contact_planning/planning_requirements.ex" => :composition,
    "lib/cadence/management/contact_planning/planning_requirements/schema.ex" => :composition,
    "lib/cadence/control/uplink_qualification.ex" => :composition,
    "lib/cadence/control/uplink_qualification/booking.ex" => :composition,
    "lib/cadence/control/uplink_qualification/session.ex" => :composition,
    "lib/cadence/control/pass_results_close_out.ex" => :composition,
    # Archive is one transaction across Ground Networks and Contacts.
    "lib/cadence/control/mission_providers/archive.ex" => :composition,
    "lib/cadence/control/mission_providers.ex" => :composition,
    # #359: composes telemetry's identity state retention rule with the contacts journal's window.
    "lib/cadence/control/configuration/spacecraft_traffic.ex" => :composition,
    "lib/cadence/control/configuration/scid_sharing.ex" => :composition,
    "lib/cadence/control/configuration/config_users.ex" => :composition,
    "lib/cadence/control/uplink_readiness.ex" => :composition,
    "lib/cadence/control/uplink_readiness/attention.ex" => :composition,
    "lib/cadence/control/uplink_readiness/groups.ex" => :composition,
    "lib/cadence/semantics.ex" => :catalog,
    "lib/cadence/data/semantics/alarm_level.ex" => :catalog,
    "lib/cadence/semantics/algorithm_plan.ex" => :catalog,
    "lib/cadence/semantics/expression_evaluator.ex" => :catalog,
    "lib/cadence/semantics/id_basis.ex" => :catalog,
    "lib/cadence/semantics/monitoring_evaluator.ex" => :catalog,
    "lib/cadence/semantics/monitoring_plan.ex" => :catalog,
    "lib/cadence/semantics/monitoring_result.ex" => :catalog,
    "lib/cadence/semantics/plan_decoder.ex" => :catalog,
    "lib/cadence/semantics/plan_index.ex" => :catalog,
    "lib/cadence/semantics/registered_implementation.ex" => :catalog,
    "lib/cadence/semantics/registered_registry.ex" => :catalog,
    "lib/cadence/semantics/result.ex" => :catalog,
    "lib/cadence/semantics/scope.ex" => :catalog,
    "lib/cadence/semantics/state.ex" => :catalog,
    "lib/cadence/data/semantics/threshold_limits.ex" => :catalog,
    "lib/cadence/semantics/update.ex" => :catalog,
    "lib/cadence/semantics/mission_model_plan_decoder.ex" => :catalog,
    "lib/cadence/data/semantics/store.ex" => :runtime,
    "lib/cadence/data/semantics/snapshot.ex" => :runtime,
    "lib/cadence/control/model_promotion.ex" => :catalog,
    "lib/cadence/control/model_promotion/approval_gate.ex" => :catalog,
    "lib/cadence/management/extensions/registry.ex" => :composition,
    "lib/cadence/management/applications/registry.ex" => :composition,
    "lib/cadence/data/process_namespace.ex" => :composition,
    "lib/cadence/data/runtime/supervisor.ex" => :composition,
    "lib/cadence/root_composition.ex" => :composition,
    "lib/cadence/platform/json_boundary.ex" => :platform,
    "lib/cadence/capability/packet_input_definition.ex" => :catalog,
    "lib/cadence/application.ex" => :composition,
    "lib/cadence/extension_catalog.ex" => :composition,
    "lib/cadence/platform/jobs.ex" => :platform,
    "lib/cadence/platform/jobs/runner.ex" => :composition,
    "lib/cadence/platform/jobs/worker.ex" => :composition,
    "lib/cadence/platform/jobs/dispatcher.ex" => :composition,
    "lib/cadence/platform/jobs/supervisor.ex" => :composition,
    "lib/cadence/platform/observability.ex" => :adapter,
    "lib/cadence/persistence.ex" => :platform,
    "lib/cadence/management/supervisor.ex" => :composition,
    "lib/cadence/control/process_namespace.ex" => :composition,
    "lib/cadence/control/supervisor.ex" => :composition,
    "lib/cadence/platform/supervisor.ex" => :composition,
    "lib/cadence/reads/supervisor.ex" => :composition,
    "lib/cadence/control/data_sources/probe_scheduler.ex" => :composition,
    "lib/cadence/platform/persistence/organization_scope.ex" => :adapter,
    "lib/cadence/capability/dispatch/binding_rule.ex" => :catalog,
    "lib/cadence/capability/dispatch/binding_set.ex" => :catalog,
    "lib/cadence/capability/dispatch/binding_set_membership.ex" => :catalog,
    "lib/cadence/capability/dispatch/capability_config.ex" => :catalog,
    "lib/cadence/capability/dispatch/capability_instance.ex" => :catalog,
    "lib/cadence/capability/dispatch/selector.ex" => :catalog,
    "lib/cadence/capability/dispatch/selector_match.ex" => :catalog,
    "lib/cadence/capability/dispatch/selector_scope.ex" => :catalog,
    "lib/cadence/capability/definition_registry.ex" => :catalog,
    "lib/cadence/capability/descriptor.ex" => :catalog,
    "lib/cadence/data/capabilities/family.ex" => :catalog,
    "lib/cadence/capability/transport_extensions/uplink_gateway/configuration.ex" => :catalog,
    "lib/cadence/capability/validation_context.ex" => :catalog,
    "lib/cadence/data/commanding/encoder.ex" => :runtime,
    "lib/cadence/data/contacts/contracts/combined_downlink_record.ex" => :runtime,
    "lib/cadence/data/contacts/contracts/downlink_diagnostic.ex" => :runtime,
    "lib/cadence/data/contacts/contracts/downlink_observation.ex" => :runtime,
    "lib/cadence/management/contacts/contracts/link_assignment.ex" => :comms,
    "lib/cadence/management/contacts/contracts/path.ex" => :comms,
    "lib/cadence/management/contacts/contracts/path_template.ex" => :comms,
    "lib/cadence/management/contacts/contracts/provider_binding.ex" => :comms,
    "lib/cadence/management/contacts/contracts/provider_profile.ex" => :comms,
    "lib/cadence/management/contacts/contracts/transport_binding.ex" => :comms,
    "lib/cadence/management/contacts/contracts/transport_profile.ex" => :comms,
    "lib/cadence/control/contacts/provider_clients/registry.ex" => :ground_networks,
    "lib/cadence/control/contacts/provider_clients/simulator_http.ex" => :ground_networks,
    "lib/cadence/control/contacts/provider_client.ex" => :ground_networks,
    "lib/cadence/control/contacts/provider_scheduling.ex" => :ground_networks,
    "lib/cadence/control/contacts/provider_scheduling/route_pins.ex" => :ground_networks,
    "lib/cadence/control/contacts/known_atom.ex" => :adapter,
    "lib/cadence/control/contact_planning/contact_plan_executions.ex" => :contacts,
    "lib/cadence/control/contact_planning/booking_outcomes.ex" => :contacts,
    "lib/cadence/control/contact_planning/fleet_automation.ex" => :contacts,
    "lib/cadence/control/contact_planning/fleet_automation_actions.ex" => :contacts,
    "lib/cadence/control/contact_planning/fleet_repairs.ex" => :contacts,
    "lib/cadence/control/contact_planning/repair_chain.ex" => :contacts,
    "lib/cadence/management/contact_planning/repair_links.ex" => :contacts,
    "lib/cadence/control/commanding/contact_fact_consumer.ex" => :commanding,
    "lib/cadence/control/derived_telemetry.ex" => :telemetry,
    "lib/cadence/control/ingress.ex" => :telemetry,
    "lib/cadence/control/runtime_fact_consumer.ex" => :commanding,
    "lib/cadence/control/missions/mission_runtime.ex" => :runtime,
    "lib/cadence/management/comms/transports.ex" => :composition,
    "lib/cadence/management/comms/config_kinds/transport.ex" => :composition,
    "lib/cadence/semantics/derived/definition.ex" => :catalog,
    "lib/cadence/semantics/derived/expression_evaluator.ex" => :catalog,
    "lib/cadence/semantics/derived/expression_parser.ex" => :catalog,
    "lib/cadence/data/cfdp/transaction_event.ex" => :telemetry,
    "lib/cadence/reads/dashboards/runtime_cache.ex" => :adapter,
    "lib/cadence/reads/dashboards/runtime_invalidation.ex" => :adapter,
    "lib/cadence/reads/dashboards/runtime_invalidation/event.ex" => :adapter,
    "lib/cadence/reads/dashboards/telemetry_revision_summary.ex" => :adapter,
    "lib/cadence/flight/ingress/raw_evidence.ex" => :comms,
    "lib/cadence/telemetry/field_definition.ex" => :catalog,
    "lib/cadence/telemetry/packet_definition.ex" => :catalog,
    "lib/cadence/data/telemetry/handlers/definition_bound_telemetry_handler.ex" => :runtime,
    "lib/cadence/data/telemetry/profiler.ex" => :adapter,
    "lib/cadence/data/provider_adapters.ex" => :runtime
  }

  @prefix_context_overrides [
    adapter: [
      "lib/cadence/platform/operational_events.ex",
      "lib/cadence/operational_events/"
    ],
    composition: [
      "lib/cadence/observability/metrics/",
      "lib/cadence/smoke/"
    ],
    runtime: [
      "lib/cadence/data/action_requests/",
      "lib/cadence/provider_adapters/"
    ],
    platform: [
      "lib/cadence/extensions/presentation/"
    ],
    catalog: [
      "lib/cadence/capabilities/definitions/",
      "lib/cadence/extensions/"
    ],
    ground_networks: [
      "lib/cadence/contacts/provider_clients/"
    ],
    comms: [
      "lib/cadence/contacts/link_assignment_store",
      "lib/cadence/contacts/path_template_store",
      "lib/cadence/contacts/profile_store"
    ],
    data_sources: [
      "lib/cadence/projections/data_sources/",
      "lib/cadence/reads/data_sources.ex",
      "lib/cadence/reads/data_sources/"
    ],
    read_models: [
      "lib/cadence/mission_events/",
      "lib/cadence/platform/operational_events.ex",
      "lib/cadence/operational_events/",
      "lib/cadence/ops/",
      "lib/cadence/projections/",
      "lib/cadence/reads/"
    ]
  ]

  @context_paths [
    identity: [
      "lib/cadence/platform/accounts.ex",
      "lib/cadence/accounts/",
      "lib/cadence/administration/",
      "lib/cadence/platform/auth.ex",
      "lib/cadence/auth/",
      "lib/cadence/platform/missions.ex",
      "lib/cadence/missions/",
      "lib/cadence/platform/organizations.ex",
      "lib/cadence/organizations/",
      "lib/cadence/management/spacecraft.ex",
      "lib/cadence/spacecraft/",
      "lib/cadence/management/spacecraft/spacecraft_store.ex",
      "lib/cadence/spacecraft_store/",
      "lib/cadence/management/spacecraft_types/spacecraft_type.ex",
      "lib/cadence/spacecraft_type/",
      "lib/cadence/management/spacecraft_types/spacecraft_type_store.ex",
      "lib/cadence/spacecraft_type_store/"
    ],
    catalog: [
      "lib/cadence/control/activation_generations.ex",
      "lib/cadence/activations/",
      "lib/cadence/management/catalog.ex",
      "lib/cadence/catalog/",
      "lib/cadence/management/governance.ex",
      "lib/cadence/governance/",
      "lib/cadence/management/mission_models.ex",
      "lib/cadence/mission_models/"
    ],
    configuration: [
      "lib/cadence/configuration.ex",
      "lib/cadence/configuration/"
    ],
    comms: [
      "lib/cadence/comms/",
      "lib/cadence/management/source_endpoints.ex",
      "lib/cadence/source_endpoints/"
    ],
    ground_networks: [
      "lib/cadence/ground_networks.ex",
      "lib/cadence/ground_networks/",
      "lib/cadence/data/provider_adapters.ex",
      "lib/cadence/provider_adapters/"
    ],
    contact_planning: ["lib/cadence/contact_planning/"],
    contacts: ["lib/cadence/contacts.ex", "lib/cadence/contacts/"],
    commanding: [
      "lib/cadence/data/action_requests/",
      "lib/cadence/control/commanding/release.ex",
      "lib/cadence/commanding/"
    ],
    runtime: [
      "lib/cadence/application_dispatch/",
      "lib/cadence/applications/",
      "lib/cadence/capabilities/",
      "lib/cadence/data/runtime.ex",
      "lib/cadence/runtime/"
    ],
    telemetry: [
      "lib/cadence/data/alarms/",
      "lib/cadence/data/derived_telemetry.ex",
      "lib/cadence/data/derived_telemetry/",
      "lib/cadence/ingress/",
      "lib/cadence/data/ingress_archive.ex",
      "lib/cadence/ingress_archive/",
      "lib/cadence/ingress_journal/",
      "lib/cadence/data/limits.ex",
      "lib/cadence/data/limits/",
      "lib/cadence/protocol/",
      "lib/cadence/data/replay.ex",
      "lib/cadence/replay/",
      "lib/cadence/data/semantics/observations.ex",
      "lib/cadence/data/semantics/observations/",
      "lib/cadence/semantics.ex",
      "lib/cadence/data/semantics/",
      "lib/cadence/data/telemetry/"
    ],
    data_sources: ["lib/cadence/data_sources/"],
    dashboards: ["lib/cadence/dashboards.ex", "lib/cadence/dashboards/"],
    platform: [
      "lib/cadence/application.ex",
      "lib/cadence/architecture/",
      "lib/cadence/platform/dev_profile.ex",
      "lib/cadence/boundary/ids.ex",
      "lib/cadence/platform/jobs.ex",
      "lib/cadence/jobs/",
      "lib/cadence/platform/listing.ex",
      "lib/cadence/platform/notifications.ex",
      "lib/cadence/notifications/",
      "lib/cadence/platform/observability.ex",
      "lib/cadence/observability/",
      "lib/cadence/persistence/",
      "lib/cadence/platform.ex",
      "lib/cadence/platform/",
      "lib/cadence/platform/repo.ex",
      "lib/cadence/secrets/"
    ]
  ]

  @plane_context_paths [
    identity: [
      "lib/cadence/management/identity",
      "lib/cadence/management/missions"
    ],
    catalog: [
      "lib/cadence/management/activations",
      "lib/cadence/control/activations"
    ],
    comms: ["lib/cadence/management/comms"],
    ground_networks: [
      "lib/cadence/management/providers",
      "lib/cadence/control/providers"
    ],
    contact_planning: ["lib/cadence/management/contacts"],
    contacts: ["lib/cadence/control/contacts"],
    commanding: [
      "lib/cadence/management/commanding",
      "lib/cadence/control/commanding"
    ],
    runtime: [
      "lib/cadence/control/mission",
      "lib/cadence/control/runtime",
      "lib/cadence/control/missions"
    ],
    telemetry: ["lib/cadence/control/alarms.ex", "lib/cadence/control/replay"],
    data_sources: [
      "lib/cadence/management/data_sources",
      "lib/cadence/management/managed_resources",
      "lib/cadence/control/data_sources",
      "lib/cadence/control/managed_resources"
    ],
    dashboards: [],
    platform: [
      "lib/cadence/management/supervisor.ex",
      "lib/cadence/control/supervisor.ex"
    ]
  ]

  @allowed %{
    identity: [:platform],
    catalog: [:identity, :platform],
    configuration: [:identity, :catalog, :platform],
    comms: [:identity, :catalog, :platform],
    ground_networks: [:identity, :comms, :platform],
    contact_planning: [:identity, :catalog, :comms, :ground_networks, :platform],
    contacts: [
      :identity,
      :comms,
      :ground_networks,
      :contact_planning,
      :runtime,
      :platform
    ],
    commanding: [:identity, :catalog, :comms, :contacts, :runtime, :telemetry, :platform],
    runtime: [:identity, :catalog, :comms, :telemetry, :platform],
    telemetry: [:identity, :catalog, :comms, :data_sources, :platform],
    data_sources: [:identity, :platform],
    dashboards: @contexts,
    read_models: @contexts,
    platform: [:platform],
    composition: @contexts ++ [:composition, :adapter],
    adapter: @contexts ++ [:composition, :adapter]
  }

  # Cross-context orchestration remains explicit even when the general matrix
  # points the other way. These are named vertical handoffs through a public
  # service, not permission for arbitrary reverse dependencies.
  @public_orchestration_edges MapSet.new([
                                # Audited send reconciliation verifies sanitized receipt hashes
                                # through the provider context's public evidence boundary.
                                {"lib/cadence/control/commanding.ex",
                                 "lib/cadence/ground_networks.ex"},
                                {"lib/cadence/control/contacts/scheduler.ex",
                                 "lib/cadence/control/missions.ex"},
                                {"lib/cadence/control/missions/recovery.ex",
                                 "lib/cadence/control/missions.ex"},
                                {"lib/cadence/control/activation_execution.ex",
                                 "lib/cadence/control/missions/reconciler.ex"},
                                {"lib/cadence/control/activation_execution.ex",
                                 "lib/cadence/control/missions.ex"},
                                {"lib/cadence/control/mission_runtime.ex",
                                 "lib/cadence/control/contacts/scheduler.ex"},
                                {"lib/cadence/control/provider_events/processor.ex",
                                 "lib/cadence/control/contacts/provider_events.ex"},
                                {"lib/cadence/control/providers.ex",
                                 "lib/cadence/control/contacts/provider_grants.ex"},
                                {"lib/cadence/management/governance.ex",
                                 "lib/cadence/management/comms/source_endpoint_references.ex"},
                                # E2 (#546): a GO records, and an unattended release compares,
                                # which withdrawn model approvals its craft ran on, through the
                                # composition context's one read of them.
                                {"lib/cadence/control/commanding/release.ex",
                                 "lib/cadence/control/model_promotion/withdrawn_pins.ex"},
                                {"lib/cadence/control/commanding/withdrawn_at_go.ex",
                                 "lib/cadence/control/model_promotion/withdrawn_pins.ex"}
                              ])

  @type context ::
          :identity
          | :catalog
          | :comms
          | :ground_networks
          | :contact_planning
          | :contacts
          | :commanding
          | :runtime
          | :telemetry
          | :data_sources
          | :dashboards
          | :read_models
          | :platform
          | :composition
          | :adapter

  @type finding :: %{
          required(:kind) => :context_direction,
          required(:source) => String.t(),
          required(:sink) => String.t(),
          required(:label) => String.t(),
          required(:fingerprint) => String.t()
        }

  @spec findings_for_edge(String.t(), String.t(), term(), (String.t() -> atom() | nil)) ::
          [finding()]
  def findings_for_edge(source, sink, label, layer_of) when is_function(layer_of, 1) do
    with source_context when not is_nil(source_context) <- classify(source),
         sink_context when not is_nil(sink_context) <- classify(sink),
         false <- source_context == sink_context,
         false <- source_context == :adapter or sink_context == :adapter,
         false <- MapSet.member?(@public_composition_values, sink),
         false <- MapSet.member?(@public_orchestration_edges, {source, sink}),
         false <- adjacent_plane_handoff?(source, sink, layer_of),
         false <- sink_context in Map.fetch!(@allowed, source_context) do
      [finding(source, source_context, sink, sink_context, label)]
    else
      _allowed_or_external -> []
    end
  end

  @spec classify(String.t()) :: context() | nil
  def classify(path) when is_binary(path) do
    cond do
      String.starts_with?(path, "lib/cadence_web/") ->
        nil

      MapSet.member?(@host_adapter_paths, path) ->
        :adapter

      context = Map.get(@file_context_overrides, path) ->
        context

      context = classify_from_paths(path, @prefix_context_overrides) ->
        context

      context = classify_from_paths(path, @plane_context_paths) ->
        context

      context = classify_from_paths(path, @context_paths) ->
        context

      true ->
        nil
    end
  end

  defp finding(source, source_context, sink, sink_context, label) do
    %{
      kind: :context_direction,
      source: source,
      sink: sink,
      label: "#{label}; #{source_context} -> #{sink_context}",
      fingerprint: Enum.join([:context_direction, source, sink], "|")
    }
  end

  defp adjacent_plane_handoff?(source, sink, layer_of) do
    source_layer = layer_of.(source)
    sink_layer = layer_of.(sink)

    source_layer in [:management, :control, :data, :reads] and
      sink_layer in [:management, :control, :data, :reads] and source_layer != sink_layer
  end

  defp classify_from_paths(path, paths) do
    Enum.find_value(paths, fn {context, prefixes} ->
      if Enum.any?(prefixes, &path_matches?(path, &1)), do: context
    end)
  end

  defp path_matches?(path, prefix), do: path == prefix or String.starts_with?(path, prefix)
end

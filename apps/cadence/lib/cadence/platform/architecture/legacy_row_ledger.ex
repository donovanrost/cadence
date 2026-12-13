defmodule Cadence.Platform.Architecture.LegacyRowLedger do
  @moduledoc """
  The path-keyed ledger of which context owns which `*_row.ex` schema files, kept
  unchanged until Z1 (planes/DAG.md). It applies only to files that have not moved:
  a moved file's path no longer matches an entry, so it silently leaves the ledger.
  Z1 deletes this module; the namespace rule `schema_internal` replaces it.
  """

  @identity_context [
    "lib/cadence/platform/accounts.ex",
    "lib/cadence/accounts/",
    "lib/cadence/platform/auth.ex",
    "lib/cadence/auth/",
    "lib/cadence/platform/missions.ex",
    "lib/cadence/missions/",
    "lib/cadence/platform/organizations.ex",
    "lib/cadence/organizations/",
    "lib/cadence/management/spacecraft/spacecraft_store.ex",
    "lib/cadence/spacecraft_store/",
    "lib/cadence/management/spacecraft_types/spacecraft_type_store.ex",
    "lib/cadence/spacecraft_type_store/"
  ]
  @catalog_context [
    "lib/cadence/control/activation_generations.ex",
    "lib/cadence/activations/",
    "lib/cadence/management/catalog.ex",
    "lib/cadence/catalog/",
    "lib/cadence/management/governance.ex",
    "lib/cadence/governance/"
  ]
  @comms_context [
    "lib/cadence/comms/",
    "lib/cadence/management/source_endpoints.ex",
    "lib/cadence/source_endpoints/"
  ]
  @contacts_context ["lib/cadence/contacts.ex", "lib/cadence/contacts/"]
  @management_contacts_context [
    "lib/cadence/management/contacts.ex",
    "lib/cadence/management/contacts/",
    "lib/cadence/management/contact_planning/automation_grants.ex",
    # #283: the grant proposal, review and decision modules, with the grants they review.
    "lib/cadence/management/contact_planning/automation_grant_review.ex",
    "lib/cadence/management/contact_planning/automation_grant_decisions.ex",
    "lib/cadence/management/contact_planning/grant_separation.ex",
    "lib/cadence/management/contact_planning/grant_narrowing.ex",
    "lib/cadence/management/contact_planning/grant_operations.ex",
    # #499: the suspension a tightening of the approval setting makes, with the grants it suspends.
    "lib/cadence/management/contact_planning/grant_suspension.ex",
    "lib/cadence/management/contact_planning/contact_plan_approvals.ex",
    "lib/cadence/management/contact_planning/contact_plans.ex",
    "lib/cadence/management/contact_planning/contact_requirement_templates.ex",
    "lib/cadence/management/contact_planning/contact_requirements.ex",
    "lib/cadence/management/contact_planning/requirement_listing.ex",
    "lib/cadence/management/contact_planning/fleet_planning_policies.ex",
    "lib/cadence/management/contact_planning/fleet_planning_runs.ex",
    "lib/cadence/management/contact_planning/repair_links.ex",
    "lib/cadence/management/contact_planning/fleet_start_inputs.ex",
    "lib/cadence/control/contact_planning/planner.ex"
  ]
  @control_contacts_context @contacts_context ++
                              [
                                "lib/cadence/control/contacts.ex",
                                "lib/cadence/control/contacts/",
                                "lib/cadence/control/contact_planning/contact_plan_executions.ex",
                                "lib/cadence/control/contact_planning/booking_outcomes.ex",
                                "lib/cadence/control/contact_planning/fleet_automation_actions.ex"
                              ]
  @limits_context ["lib/cadence/data/limits.ex", "lib/cadence/data/limits/"]
  @jobs_context ["lib/cadence/platform/jobs.ex", "lib/cadence/jobs/"]
  @notifications_context ["lib/cadence/platform/notifications.ex", "lib/cadence/notifications/"]
  @applications_context ["lib/cadence/applications/"]
  @dashboards_context ["lib/cadence/dashboards/"]
  @derived_telemetry_context [
    "lib/cadence/data/derived_telemetry.ex",
    "lib/cadence/data/derived_telemetry/"
  ]
  @ground_networks_context ["lib/cadence/ground_networks/"]
  @ingress_archive_context [
    "lib/cadence/data/ingress_archive.ex",
    "lib/cadence/ingress_archive/"
  ]
  @operational_events_context [
    "lib/cadence/platform/operational_events.ex",
    "lib/cadence/operational_events/"
  ]
  @protocol_record_archive_context [
    "lib/cadence/data/protocol/record_archive.ex",
    "lib/cadence/protocol/record_archive/"
  ]
  @projections_context [
    "lib/cadence/projections/",
    "lib/cadence/reads/mission_events.ex"
  ]
  @telemetry_context ["lib/cadence/data/telemetry/"]
  @context_owned_schemas [
    {[
       "lib/cadence/accounts/",
       "lib/cadence/missions/",
       "lib/cadence/organizations/",
       "lib/cadence/spacecraft_store/",
       "lib/cadence/spacecraft_type_store/"
     ], @identity_context},
    {["lib/cadence/activations/", "lib/cadence/catalog/", "lib/cadence/governance/"],
     @catalog_context},
    {["lib/cadence/comms/", "lib/cadence/source_endpoints/"], @comms_context},
    {[
       "lib/cadence/contacts/contact_store/",
       "lib/cadence/contacts/link_assignment_store/",
       "lib/cadence/contacts/path_template_store/",
       "lib/cadence/contacts/profile_store/"
     ], @contacts_context},
    {["lib/cadence/management/contacts/store/"], @management_contacts_context},
    {["lib/cadence/control/contacts/store/"], @control_contacts_context},
    {["lib/cadence/control/replay/store/"],
     [
       "lib/cadence/data/replay/store.ex",
       "lib/cadence/control/replay/store/",
       "lib/cadence/data/replay.ex"
     ]},
    {["lib/cadence/data/limits/store/"],
     [
       "lib/cadence/data/limits/store.ex",
       "lib/cadence/data/limits/store/"
     ]},
    {["lib/cadence/data/limits/"], @limits_context},
    {["lib/cadence/data/alarms/"], ["lib/cadence/alarms/"]},
    {["lib/cadence/jobs/"], @jobs_context},
    {["lib/cadence/notifications/"], @notifications_context},
    {["lib/cadence/applications/"], @applications_context},
    {["lib/cadence/dashboards/"], @dashboards_context},
    {["lib/cadence/data/derived_telemetry/store/"],
     [
       "lib/cadence/data/derived_telemetry/store.ex",
       "lib/cadence/data/derived_telemetry/store/"
     ]},
    {["lib/cadence/data/derived_telemetry/"], @derived_telemetry_context},
    {["lib/cadence/ground_networks/"], @ground_networks_context},
    {[
       "lib/cadence/ingress_archive/file_system/",
       "lib/cadence/ingress_archive/postgres/"
     ], @ingress_archive_context},
    {["lib/cadence/operational_events/"], @operational_events_context},
    {[
       "lib/cadence/protocol/record_archive/file_system/",
       "lib/cadence/protocol/record_archive/postgres/"
     ], @protocol_record_archive_context},
    {["lib/cadence/projections/"], @projections_context},
    {["lib/cadence/data/telemetry/storage/observation_identity_states/"], @telemetry_context},
    {[
       "lib/cadence/data/telemetry/sample_records/"
     ],
     [
       "lib/cadence/data/telemetry/sample_records.ex",
       "lib/cadence/data/telemetry/sample_records/"
     ]},
    {[
       "lib/cadence/data/telemetry/current_value_store/postgres/"
     ],
     [
       "lib/cadence/data/telemetry/current_value_store.ex",
       "lib/cadence/data/telemetry/current_value_store/"
     ]},
    {[
       "lib/cadence/projections/mission_events/store/"
     ],
     [
       "lib/cadence/reads/mission_events/projection.ex",
       "lib/cadence/projections/mission_events/",
       "lib/cadence/reads/mission_events.ex"
     ]},
    {[
       "lib/cadence/runtime/downlink_records/"
     ],
     [
       "lib/cadence/data/runtime/downlink_records.ex",
       "lib/cadence/runtime/downlink_records/"
     ]},
    {[
       "lib/cadence/runtime/managed_records/"
     ],
     [
       "lib/cadence/data/runtime/managed_records.ex",
       "lib/cadence/runtime/managed_records/"
     ]},
    {["lib/cadence/runtime/transport_records/"],
     [
       "lib/cadence/data/runtime/transport_records.ex",
       "lib/cadence/runtime/transport_records/"
     ]}
  ]

  @doc "True when `sink` is a context-owned row file and `source` is outside that context."
  @spec cross_context_schema?(String.t(), String.t()) :: boolean()
  def cross_context_schema?(source, sink) do
    case Enum.find(@context_owned_schemas, fn {schema_paths, _context_paths} ->
           String.ends_with?(sink, "_row.ex") and path_in_context?(sink, schema_paths)
         end) do
      {_schema_paths, context_paths} -> not path_in_context?(source, context_paths)
      nil -> false
    end
  end

  defp path_in_context?(path, context_paths) do
    Enum.any?(context_paths, fn context_path ->
      path == context_path or String.starts_with?(path, context_path)
    end)
  end
end

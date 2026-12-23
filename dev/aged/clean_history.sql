-- Removes everything the aged build writes (so a rebuild starts from the seed). QuestDB is truncated
-- by the caller. Triggers off: some history tables are append-only by trigger.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL session_replication_role = replica;
TRUNCATE contacts.scheduled_contact_revisions, contacts.provider_reservation_changes, contacts.provider_change_approvals,
  contact_planning.contact_plan_execution_items, commanding.command_approvals, commanding.command_group_events,
  contacts.scheduled_contacts, contacts.provider_reservations, contacts.realized_contacts,
  contacts.contact_pass_results, contacts.contact_actions,
  commanding.command_groups, commanding.command_requests, commanding.command_queue_entries,
  commanding.command_release_attempts, commanding.command_verifier_instances,
  telemetry.telemetry_limit_events, telemetry.alarm_episodes, telemetry.alarm_episode_events,
  workspace.mission_events,
  contact_planning.contact_plan_approvals, contact_planning.contact_plan_submissions,
  contact_planning.contact_plan_run_refs, contact_planning.contact_plan_requirement_refs,
  contact_planning.contact_plan_opportunity_refs, contact_planning.contact_opportunity_snapshots,
  contact_planning.contact_planning_searches, contact_planning.contact_planning_runs,
  contact_planning.contact_plan_versions, contact_planning.contact_plans CASCADE;
-- the organization audit is a read model of the sources truncated above (and of the seed's own
-- history): an incremental refresh never drops an entry whose source row is gone, so the reset's
-- entries (a fixture command group) would link groups that no longer exist (QA-MS3c03). With no
-- build row the next refresh is a full rebuild from the sources.
DELETE FROM workspace.organization_audit_entries;
DELETE FROM workspace.organization_audit_builds;
-- provider events and evidence the build wrote (the seed's own have no aged mark)
DELETE FROM ground_network.provider_event_inbox WHERE provider_evidence_id IN
  (SELECT provider_evidence_id FROM ground_network.provider_evidence WHERE metadata -> 'value' ->> 'aged' = 'true');
DELETE FROM ground_network.provider_evidence WHERE metadata -> 'value' ->> 'aged' = 'true';
-- configuration history after the seed's four revisions, and the activations the build wrote
DELETE FROM fleet.mission_config_revision_entries WHERE revision_number >= 5;
DELETE FROM fleet.mission_config_revisions WHERE revision_number >= 5;
DELETE FROM fleet.mission_config_reviews WHERE change_set_id IN
  (SELECT change_set_id FROM fleet.mission_config_change_sets WHERE applied_revision_number >= 5);
DELETE FROM fleet.mission_config_ops WHERE change_set_id IN
  (SELECT change_set_id FROM fleet.mission_config_change_sets WHERE applied_revision_number >= 5);
DELETE FROM fleet.mission_config_changes WHERE change_set_id IN
  (SELECT change_set_id FROM fleet.mission_config_change_sets WHERE applied_revision_number >= 5);
DELETE FROM fleet.mission_config_change_sets WHERE applied_revision_number >= 5;
UPDATE fleet.mission_config_heads h SET revision_number = r.revision_number, revision_id = r.revision_id
  FROM (SELECT DISTINCT ON (mission_id) mission_id, revision_number, revision_id FROM fleet.mission_config_revisions
        ORDER BY mission_id, revision_number DESC) r WHERE h.mission_id = r.mission_id;
DELETE FROM fleet.activation_executions WHERE activation_request_id IN
  (SELECT activation_request_id FROM fleet.activation_requests WHERE metadata -> 'value' ->> 'aged' = 'true');
DELETE FROM fleet.activation_decisions WHERE activation_request_id IN
  (SELECT activation_request_id FROM fleet.activation_requests WHERE metadata -> 'value' ->> 'aged' = 'true');
DELETE FROM fleet.activation_requests WHERE metadata -> 'value' ->> 'aged' = 'true';
-- the requirements the planner made (the seed's own are made by a person)
DELETE FROM contact_planning.contact_requirement_versions WHERE created_by = 'cadence';
DELETE FROM contact_planning.contact_requirements WHERE created_by = 'cadence';
DELETE FROM platform.operational_events WHERE metadata_document -> 'value' ->> 'aged' = 'true';
COMMIT;

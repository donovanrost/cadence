--
-- PostgreSQL database dump
--

-- Dumped from database version 14.18 (Homebrew)
-- Dumped by pg_dump version 14.18 (Homebrew)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: contact_planning; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA contact_planning;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: automation_grant_decisions; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.automation_grant_decisions (
    automation_grant_decision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    automation_grant_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    decision character varying(255) NOT NULL,
    actor_kind character varying(255) NOT NULL,
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    reason text,
    decided_at timestamp without time zone NOT NULL,
    digest character varying(255),
    previous_digest character varying(255),
    policy_document jsonb,
    separated_from character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    admin_mode boolean DEFAULT false NOT NULL,
    CONSTRAINT automation_grant_decisions_decision CHECK ((decision IN ('proposed', 'not_required', 'approved', 'rejected', 'revoked', 'narrowed', 'withdrawn', 'suspended', 'resumed')))
);

--
-- Name: automation_grant_operations; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.automation_grant_operations (
    automation_grant_operation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    operation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    automation_grant_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    action character varying(255) NOT NULL,
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    request_sha256 character varying(255) NOT NULL,
    response_status integer NOT NULL,
    response_document jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: automation_grants; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.automation_grants (
    automation_grant_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    service_identity_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_policy_version integer NOT NULL,
    allowed_actions character varying(255)[] NOT NULL,
    maximum_horizon_seconds integer NOT NULL,
    maximum_contacts integer NOT NULL,
    maximum_estimated_cost_micros bigint,
    currency character varying(255),
    maximum_execution_concurrency integer NOT NULL,
    valid_from timestamp without time zone,
    valid_until timestamp without time zone,
    lifecycle_state character varying(255) NOT NULL,
    approved_by character varying(255),
    approved_at timestamp without time zone,
    approval_reason text NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    revoked_by character varying(255),
    revoked_at timestamp without time zone,
    revocation_reason text DEFAULT ''::text NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    validity_seconds integer,
    proposed_by character varying(255),
    proposed_at timestamp without time zone,
    proposal_expires_at timestamp without time zone,
    rejected_by character varying(255),
    rejected_at timestamp without time zone,
    rejection_reason character varying(255),
    withdrawn_by character varying(255),
    withdrawn_at timestamp without time zone,
    replaces_grant_id character varying(255) COLLATE pg_catalog."C",
    approval_policy jsonb,
    suspended_by character varying(255),
    suspended_at timestamp without time zone,
    suspension_revision character varying(255),
    suspension_level character varying(255),
    resumed_by character varying(255),
    resumed_at timestamp without time zone,
    CONSTRAINT automation_grants_bounds_positive CHECK (((maximum_horizon_seconds > 0) AND (maximum_contacts > 0) AND (maximum_execution_concurrency > 0) AND ((maximum_estimated_cost_micros IS NULL) OR (maximum_estimated_cost_micros >= 0)))),
    CONSTRAINT automation_grants_cost_currency_check CHECK (((maximum_estimated_cost_micros IS NULL) = (currency IS NULL))),
    CONSTRAINT automation_grants_policy_version_positive CHECK ((fleet_planning_policy_version > 0)),
    CONSTRAINT automation_grants_state_check CHECK ((lifecycle_state IN ('proposed', 'active', 'suspended', 'rejected', 'revoked', 'withdrawn'))),
    CONSTRAINT automation_grants_state_shape CHECK (((proposed_by IS NOT NULL) AND (proposed_at IS NOT NULL) AND (proposal_expires_at IS NOT NULL) AND (validity_seconds > 0) AND ((((lifecycle_state)::text = 'proposed'::text) AND (approved_by IS NULL) AND (approved_at IS NULL) AND (valid_from IS NULL) AND (revoked_by IS NULL) AND (rejected_by IS NULL) AND (withdrawn_by IS NULL)) OR (((lifecycle_state)::text = 'active'::text) AND (approved_by IS NOT NULL) AND (approved_at IS NOT NULL) AND (valid_from IS NOT NULL) AND (revoked_by IS NULL) AND (revoked_at IS NULL) AND (rejected_by IS NULL) AND (withdrawn_by IS NULL)) OR (((lifecycle_state)::text = 'suspended'::text) AND (approved_by IS NOT NULL) AND (approved_at IS NOT NULL) AND (valid_from IS NOT NULL) AND (suspended_by IS NOT NULL) AND (suspended_at IS NOT NULL) AND (revoked_by IS NULL) AND (revoked_at IS NULL) AND (rejected_by IS NULL) AND (withdrawn_by IS NULL)) OR (((lifecycle_state)::text = 'revoked'::text) AND (approved_by IS NOT NULL) AND (valid_from IS NOT NULL) AND (revoked_by IS NOT NULL) AND (revoked_at IS NOT NULL)) OR (((lifecycle_state)::text = 'rejected'::text) AND (approved_by IS NULL) AND (rejected_by IS NOT NULL) AND (rejected_at IS NOT NULL) AND (COALESCE(TRIM(BOTH FROM rejection_reason), ''::text) <> ''::text)) OR (((lifecycle_state)::text = 'withdrawn'::text) AND (approved_by IS NULL) AND (withdrawn_by IS NOT NULL) AND (withdrawn_at IS NOT NULL))))),
    CONSTRAINT automation_grants_validity_check CHECK ((((valid_from IS NULL) AND (valid_until IS NULL)) OR ((valid_from IS NOT NULL) AND (valid_until IS NOT NULL) AND (valid_from < valid_until))))
);

--
-- Name: contact_opportunity_snapshots; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_opportunity_snapshots (
    contact_opportunity_snapshot_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_planning_search_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_version integer NOT NULL,
    provider_opportunity_ref character varying(255) NOT NULL,
    starts_at timestamp without time zone NOT NULL,
    ends_at timestamp without time zone NOT NULL,
    expires_at timestamp without time zone NOT NULL,
    availability character varying(255) NOT NULL,
    estimated_capacity_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    synthetic boolean DEFAULT false NOT NULL,
    normalized_opportunity_document jsonb NOT NULL,
    evaluation_document jsonb NOT NULL,
    eligible boolean NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    captured_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_opportunity_snapshots_time_check CHECK ((starts_at < ends_at))
);

--
-- Name: contact_plan_approvals; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_plan_approvals (
    contact_plan_approval_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_version integer NOT NULL,
    decision character varying(255) NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    reason text,
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    actor_document jsonb NOT NULL,
    decided_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    actor_kind character varying(255) DEFAULT 'user'::character varying NOT NULL,
    automation_grant_id character varying(255) COLLATE pg_catalog."C",
    automation_grant_content_sha256 character varying(255),
    exceptions_document jsonb[] DEFAULT ARRAY[]::jsonb[] NOT NULL,
    policy_document jsonb,
    separated_from text[] DEFAULT ARRAY[]::text[] NOT NULL,
    skipped_document jsonb[],
    CONSTRAINT contact_plan_approvals_actor_kind_check CHECK ((actor_kind IN ('user', 'service'))),
    CONSTRAINT contact_plan_approvals_automation_shape CHECK (((((actor_kind)::text = 'user'::text) AND (automation_grant_id IS NULL) AND (automation_grant_content_sha256 IS NULL)) OR (((actor_kind)::text = 'service'::text) AND (automation_grant_id IS NOT NULL) AND (automation_grant_content_sha256 IS NOT NULL)))),
    CONSTRAINT contact_plan_approvals_decision_check CHECK ((decision IN ('approved', 'rejected')))
);

--
-- Name: contact_plan_execution_items; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_plan_execution_items (
    contact_plan_execution_item_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_version integer NOT NULL,
    contact_opportunity_snapshot_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    idempotency_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    lifecycle_state character varying(255) NOT NULL,
    provider_reservation_id character varying(255) COLLATE pg_catalog."C",
    attempt_count integer DEFAULT 0 NOT NULL,
    last_error_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_plan_execution_items_attempts_check CHECK ((attempt_count >= 0)),
    CONSTRAINT contact_plan_execution_items_state_check CHECK ((lifecycle_state IN ('pending', 'requesting', 'reserved', 'uncertain', 'rejected', 'failed', 'skipped')))
);

--
-- Name: contact_plan_operations; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_plan_operations (
    contact_plan_operation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    operation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    action character varying(255) NOT NULL,
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    request_sha256 character varying(255) NOT NULL,
    response_status integer NOT NULL,
    response_document jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: contact_plan_opportunity_refs; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_plan_opportunity_refs (
    contact_plan_opportunity_ref_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_version integer NOT NULL,
    contact_opportunity_snapshot_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    disposition character varying(255) NOT NULL,
    selection_order integer NOT NULL,
    reason_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT contact_plan_opportunity_refs_disposition_check CHECK ((disposition IN ('selected', 'locked', 'rejected'))),
    CONSTRAINT contact_plan_opportunity_refs_order_check CHECK ((selection_order >= 0))
);

--
-- Name: contact_plan_requirement_refs; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_plan_requirement_refs (
    contact_plan_requirement_ref_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_version integer NOT NULL,
    contact_requirement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_version integer NOT NULL
);

--
-- Name: contact_plan_run_refs; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_plan_run_refs (
    contact_plan_run_ref_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_version integer NOT NULL,
    contact_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C"
);

--
-- Name: contact_plan_submissions; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_plan_submissions (
    contact_plan_submission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_version integer NOT NULL,
    round integer NOT NULL,
    actor_document jsonb NOT NULL,
    note text,
    unchanged boolean DEFAULT false NOT NULL,
    acknowledgements_document jsonb[] DEFAULT ARRAY[]::jsonb[] NOT NULL,
    submitted_at timestamp without time zone NOT NULL,
    policy_document jsonb
);

--
-- Name: contact_plan_versions; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_plan_versions (
    contact_plan_version_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    requirement_refs_document jsonb NOT NULL,
    planning_run_refs_document jsonb NOT NULL,
    selected_snapshot_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    rejected_snapshot_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    coverage_document jsonb NOT NULL,
    conflict_document jsonb NOT NULL,
    unsatisfied_document jsonb NOT NULL,
    policy_snapshot_document jsonb NOT NULL,
    rationale text DEFAULT ''::text NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    created_at timestamp without time zone NOT NULL,
    locked_snapshot_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    CONSTRAINT contact_plan_versions_positive CHECK ((version > 0))
);

--
-- Name: contact_planning_runs; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_planning_runs (
    contact_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    requested_by character varying(255) NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    summary_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_planning_runs_state_check CHECK ((lifecycle_state IN ('running', 'completed', 'partial', 'failed')))
);

--
-- Name: contact_planning_searches; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_planning_searches (
    contact_planning_search_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    route_key text NOT NULL COLLATE pg_catalog."C",
    route_order integer NOT NULL,
    provider_id character varying(255) COLLATE pg_catalog."C",
    provider_version integer,
    provider_account_id character varying(255) COLLATE pg_catalog."C",
    provider_account_version integer,
    provider_account_grant_id character varying(255) COLLATE pg_catalog."C",
    provider_account_grant_version integer,
    provider_display_name character varying(255),
    outcome character varying(255) NOT NULL,
    opportunity_count integer DEFAULT 0 NOT NULL,
    route_binding_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    readiness_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    error_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_planning_searches_counts_check CHECK (((route_order >= 0) AND (opportunity_count >= 0))),
    CONSTRAINT contact_planning_searches_outcome_check CHECK ((outcome IN ('succeeded_with_results', 'succeeded_without_results', 'not_ready', 'excluded_by_requirement', 'failed')))
);

--
-- Name: contact_plans; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_plans (
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    current_version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    lifecycle_changed_by character varying(255) NOT NULL,
    lifecycle_changed_at timestamp without time zone NOT NULL,
    lifecycle_reason text DEFAULT ''::text NOT NULL,
    approved_version integer,
    approved_at timestamp without time zone,
    approved_by character varying(255),
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    operation_id character varying(255) COLLATE pg_catalog."C",
    CONSTRAINT contact_plans_approval_shape CHECK ((((approved_version IS NULL) AND (approved_at IS NULL) AND (approved_by IS NULL)) OR ((approved_version IS NOT NULL) AND (approved_at IS NOT NULL) AND (approved_by IS NOT NULL)))),
    CONSTRAINT contact_plans_state_check CHECK ((lifecycle_state IN ('draft', 'pending_approval', 'approved', 'executing', 'partially_reserved', 'reserved', 'failed', 'canceled', 'superseded', 'windows_closed'))),
    CONSTRAINT contact_plans_versions_positive CHECK (((current_version > 0) AND ((approved_version IS NULL) OR (approved_version > 0))))
);

--
-- Name: contact_requirement_occurrences; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_requirement_occurrences (
    contact_requirement_occurrence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_template_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_template_version integer NOT NULL,
    occurrence_at timestamp without time zone NOT NULL,
    generation_state character varying(255) NOT NULL,
    generated_contact_requirement_id character varying(255) COLLATE pg_catalog."C",
    generated_contact_requirement_version integer,
    error_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    materialized_by character varying(255) NOT NULL,
    materialized_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    CONSTRAINT contact_requirement_occurrences_generated_binding_check CHECK ((((generation_state)::text <> 'generated'::text) OR ((generated_contact_requirement_id IS NOT NULL) AND (generated_contact_requirement_version IS NOT NULL)))),
    CONSTRAINT contact_requirement_occurrences_state_check CHECK ((generation_state IN ('materializing', 'generated', 'failed'))),
    CONSTRAINT contact_requirement_occurrences_version_positive CHECK (((contact_requirement_template_version > 0) AND ((generated_contact_requirement_version IS NULL) OR (generated_contact_requirement_version > 0))))
);

--
-- Name: contact_requirement_template_versions; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_requirement_template_versions (
    contact_requirement_template_version_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_template_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    schedule_document jsonb NOT NULL,
    requirement_document jsonb NOT NULL,
    catch_up_policy_document jsonb NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    created_at timestamp without time zone NOT NULL,
    name text NOT NULL,
    target_document jsonb NOT NULL,
    CONSTRAINT contact_requirement_template_versions_version_positive CHECK ((version > 0))
);

--
-- Name: contact_requirement_templates; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_requirement_templates (
    contact_requirement_template_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    current_version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    lifecycle_changed_by character varying(255) NOT NULL,
    lifecycle_changed_at timestamp without time zone NOT NULL,
    lifecycle_reason text DEFAULT ''::text NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_requirement_templates_current_version_positive CHECK ((current_version > 0)),
    CONSTRAINT contact_requirement_templates_lifecycle_state_check CHECK ((lifecycle_state IN ('active', 'paused', 'closed')))
);

--
-- Name: contact_requirement_versions; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_requirement_versions (
    contact_requirement_version_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    service_direction character varying(255) NOT NULL,
    contact_intent character varying(255) NOT NULL,
    earliest_start timestamp without time zone NOT NULL,
    latest_end timestamp without time zone NOT NULL,
    success_measure character varying(255) NOT NULL,
    minimum_duration_seconds integer,
    preferred_duration_seconds integer,
    minimum_data_volume_bytes bigint,
    contact_count integer DEFAULT 1 NOT NULL,
    minimum_separation_seconds integer DEFAULT 0 NOT NULL,
    priority character varying(255) DEFAULT 'routine'::character varying NOT NULL,
    provider_constraints_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    station_constraints_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    policy_constraints_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    approval_policy_document jsonb DEFAULT '{"mode": "manual"}'::jsonb NOT NULL,
    rationale text DEFAULT ''::text NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    created_at timestamp without time zone NOT NULL,
    max_gap_seconds integer,
    CONSTRAINT contact_requirement_versions_direction_check CHECK ((service_direction IN ('downlink', 'uplink', 'bidirectional', 'tracking'))),
    CONSTRAINT contact_requirement_versions_duration_order CHECK (((preferred_duration_seconds IS NULL) OR (minimum_duration_seconds IS NULL) OR (preferred_duration_seconds >= minimum_duration_seconds))),
    CONSTRAINT contact_requirement_versions_positive_values CHECK (((version > 0) AND (contact_count > 0) AND (minimum_separation_seconds >= 0) AND ((minimum_duration_seconds IS NULL) OR (minimum_duration_seconds > 0)) AND ((preferred_duration_seconds IS NULL) OR (preferred_duration_seconds > 0)) AND ((minimum_data_volume_bytes IS NULL) OR (minimum_data_volume_bytes > 0)))),
    CONSTRAINT contact_requirement_versions_priority_check CHECK ((priority IN ('routine', 'high', 'critical'))),
    CONSTRAINT contact_requirement_versions_success_measure_check CHECK (((success_measure IN ('any_contact', 'minimum_duration', 'minimum_data_volume', 'contact_count')) AND (((success_measure)::text <> 'minimum_duration'::text) OR (minimum_duration_seconds IS NOT NULL)) AND (((success_measure)::text <> 'minimum_data_volume'::text) OR (minimum_data_volume_bytes IS NOT NULL)))),
    CONSTRAINT contact_requirement_versions_time_range CHECK ((earliest_start < latest_end))
);

--
-- Name: contact_requirements; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.contact_requirements (
    contact_requirement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    current_version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    lifecycle_changed_by character varying(255) NOT NULL,
    lifecycle_changed_at timestamp without time zone NOT NULL,
    lifecycle_reason text DEFAULT ''::text NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_requirements_current_version_positive CHECK ((current_version > 0)),
    CONSTRAINT contact_requirements_lifecycle_state_check CHECK ((lifecycle_state IN ('active', 'closed', 'canceled')))
);

--
-- Name: fleet_automation_actions; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.fleet_automation_actions (
    fleet_automation_action_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    idempotency_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    automation_grant_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    automation_grant_content_sha256 character varying(255) NOT NULL,
    service_identity_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) COLLATE pg_catalog."C",
    contact_plan_version integer,
    action character varying(255) NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    attempt_count integer DEFAULT 1 NOT NULL,
    evidence_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    result_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    error_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT fleet_automation_actions_action_check CHECK ((action IN ('plan', 'repair', 'submit', 'approve', 'execute'))),
    CONSTRAINT fleet_automation_actions_attempt_count_check CHECK ((attempt_count > 0)),
    CONSTRAINT fleet_automation_actions_plan_binding_check CHECK (((contact_plan_id IS NULL) = (contact_plan_version IS NULL))),
    CONSTRAINT fleet_automation_actions_state_check CHECK ((lifecycle_state IN ('running', 'succeeded', 'failed', 'skipped')))
);

--
-- Name: fleet_planning_decisions; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.fleet_planning_decisions (
    fleet_planning_decision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_opportunity_snapshot_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    disposition character varying(255) NOT NULL,
    score bigint NOT NULL,
    rank integer,
    hard_constraint_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    explanation_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    score_document_sha256 character varying(255) NOT NULL,
    CONSTRAINT fleet_planning_decisions_disposition_check CHECK ((disposition IN ('selected', 'displaced', 'ineligible', 'locked'))),
    CONSTRAINT fleet_planning_decisions_rank_positive CHECK (((rank IS NULL) OR (rank > 0)))
);

--
-- Name: fleet_planning_policies; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.fleet_planning_policies (
    fleet_planning_policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    current_version integer NOT NULL,
    active_version integer,
    lifecycle_state character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    lifecycle_changed_by character varying(255) NOT NULL,
    lifecycle_changed_at timestamp without time zone NOT NULL,
    lifecycle_reason text DEFAULT ''::text NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT fleet_planning_policies_lifecycle_state_check CHECK ((lifecycle_state IN ('draft', 'active', 'retired'))),
    CONSTRAINT fleet_planning_policies_versions_positive CHECK (((current_version > 0) AND ((active_version IS NULL) OR (active_version > 0))))
);

--
-- Name: fleet_planning_policy_approvals; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.fleet_planning_policy_approvals (
    fleet_planning_policy_approval_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_policy_version integer NOT NULL,
    decision character varying(255) NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    reason text NOT NULL,
    actor_user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    actor_document jsonb NOT NULL,
    decided_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    policy_document jsonb,
    CONSTRAINT fleet_planning_policy_approvals_decision_check CHECK ((decision IN ('approved', 'rejected'))),
    CONSTRAINT fleet_planning_policy_approvals_version_positive CHECK ((fleet_planning_policy_version > 0))
);

--
-- Name: fleet_planning_policy_versions; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.fleet_planning_policy_versions (
    fleet_planning_policy_version_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    horizon_document jsonb NOT NULL,
    scoring_document jsonb NOT NULL,
    resource_policy_document jsonb NOT NULL,
    budget_quota_document jsonb NOT NULL,
    redundancy_document jsonb NOT NULL,
    automation_repair_document jsonb NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    created_at timestamp without time zone NOT NULL,
    reason text,
    CONSTRAINT fleet_planning_policy_versions_version_positive CHECK ((version > 0))
);

--
-- Name: fleet_planning_run_requirement_refs; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.fleet_planning_run_requirement_refs (
    fleet_planning_run_requirement_ref_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_version integer NOT NULL,
    contact_planning_run_id character varying(255) COLLATE pg_catalog."C",
    input_state character varying(255) NOT NULL,
    result_state character varying(255) NOT NULL,
    explanation_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    input_content_sha256 character varying(255) NOT NULL,
    CONSTRAINT fleet_planning_run_requirement_refs_input_state_check CHECK ((input_state IN ('pending', 'searching', 'searched', 'failed'))),
    CONSTRAINT fleet_planning_run_requirement_refs_result_state_check CHECK ((result_state IN ('pending', 'satisfied', 'partial', 'unsatisfied', 'failed'))),
    CONSTRAINT fleet_planning_run_requirement_refs_version_positive CHECK ((contact_requirement_version > 0))
);

--
-- Name: fleet_planning_runs; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.fleet_planning_runs (
    fleet_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    lifecycle_state character varying(255) NOT NULL,
    phase character varying(255) NOT NULL,
    trigger_kind character varying(255) NOT NULL,
    fleet_planning_policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_policy_version integer NOT NULL,
    algorithm_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    algorithm_version integer NOT NULL,
    horizon_start timestamp without time zone NOT NULL,
    horizon_end timestamp without time zone NOT NULL,
    source_fleet_planning_run_id character varying(255) COLLATE pg_catalog."C",
    source_contact_plan_id character varying(255) COLLATE pg_catalog."C",
    source_contact_plan_version integer,
    candidate_contact_plan_id character varying(255) COLLATE pg_catalog."C",
    candidate_contact_plan_version integer,
    input_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    progress_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    result_summary_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    failure_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    trigger_actor_document jsonb NOT NULL,
    triggered_by character varying(255) NOT NULL,
    started_at timestamp without time zone,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    operation_id character varying(255) COLLATE pg_catalog."C",
    CONSTRAINT fleet_planning_runs_candidate_binding_check CHECK (((candidate_contact_plan_id IS NULL) = (candidate_contact_plan_version IS NULL))),
    CONSTRAINT fleet_planning_runs_horizon_check CHECK ((horizon_start < horizon_end)),
    CONSTRAINT fleet_planning_runs_phase_check CHECK ((phase IN ('queued', 'materializing', 'searching', 'optimizing', 'materializing_plan', 'finished'))),
    CONSTRAINT fleet_planning_runs_source_binding_check CHECK ((((trigger_kind)::text <> 'repair'::text) OR ((source_fleet_planning_run_id IS NOT NULL) AND (source_contact_plan_id IS NOT NULL) AND (source_contact_plan_version IS NOT NULL)))),
    CONSTRAINT fleet_planning_runs_state_check CHECK ((lifecycle_state IN ('queued', 'running', 'completed', 'partial', 'failed', 'canceled'))),
    CONSTRAINT fleet_planning_runs_trigger_check CHECK ((trigger_kind IN ('manual', 'scheduled', 'repair'))),
    CONSTRAINT fleet_planning_runs_versions_positive CHECK (((fleet_planning_policy_version > 0) AND (algorithm_version > 0) AND ((source_contact_plan_version IS NULL) OR (source_contact_plan_version > 0)) AND ((candidate_contact_plan_version IS NULL) OR (candidate_contact_plan_version > 0))))
);

--
-- Name: fleet_planning_score_documents; Type: TABLE; Schema: contact_planning; Owner: -
--

CREATE TABLE contact_planning.fleet_planning_score_documents (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    score_document_sha256 character varying(255) NOT NULL,
    score_document jsonb NOT NULL
);

--
-- Name: automation_grant_decisions automation_grant_decisions_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.automation_grant_decisions
    ADD CONSTRAINT automation_grant_decisions_pkey PRIMARY KEY (automation_grant_decision_id);

--
-- Name: automation_grant_operations automation_grant_operations_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.automation_grant_operations
    ADD CONSTRAINT automation_grant_operations_pkey PRIMARY KEY (automation_grant_operation_id);

--
-- Name: automation_grants automation_grants_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.automation_grants
    ADD CONSTRAINT automation_grants_pkey PRIMARY KEY (automation_grant_id);

--
-- Name: contact_opportunity_snapshots contact_opportunity_snapshots_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_opportunity_snapshots
    ADD CONSTRAINT contact_opportunity_snapshots_pkey PRIMARY KEY (contact_opportunity_snapshot_id);

--
-- Name: contact_plan_approvals contact_plan_approvals_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_approvals
    ADD CONSTRAINT contact_plan_approvals_pkey PRIMARY KEY (contact_plan_approval_id);

--
-- Name: contact_plan_execution_items contact_plan_execution_items_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_execution_items
    ADD CONSTRAINT contact_plan_execution_items_pkey PRIMARY KEY (contact_plan_execution_item_id);

--
-- Name: contact_plan_operations contact_plan_operations_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_operations
    ADD CONSTRAINT contact_plan_operations_pkey PRIMARY KEY (contact_plan_operation_id);

--
-- Name: contact_plan_opportunity_refs contact_plan_opportunity_refs_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_opportunity_refs
    ADD CONSTRAINT contact_plan_opportunity_refs_pkey PRIMARY KEY (contact_plan_opportunity_ref_id);

--
-- Name: contact_plan_requirement_refs contact_plan_requirement_refs_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_requirement_refs
    ADD CONSTRAINT contact_plan_requirement_refs_pkey PRIMARY KEY (contact_plan_requirement_ref_id);

--
-- Name: contact_plan_run_refs contact_plan_run_refs_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_run_refs
    ADD CONSTRAINT contact_plan_run_refs_pkey PRIMARY KEY (contact_plan_run_ref_id);

--
-- Name: contact_plan_submissions contact_plan_submissions_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_submissions
    ADD CONSTRAINT contact_plan_submissions_pkey PRIMARY KEY (contact_plan_submission_id);

--
-- Name: contact_plan_versions contact_plan_versions_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_versions
    ADD CONSTRAINT contact_plan_versions_pkey PRIMARY KEY (contact_plan_version_id);

--
-- Name: contact_plan_versions contact_plan_versions_scope_uniq; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_versions
    ADD CONSTRAINT contact_plan_versions_scope_uniq UNIQUE (organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_planning_runs contact_planning_runs_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_planning_runs
    ADD CONSTRAINT contact_planning_runs_pkey PRIMARY KEY (contact_planning_run_id);

--
-- Name: contact_planning_searches contact_planning_searches_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_planning_searches
    ADD CONSTRAINT contact_planning_searches_pkey PRIMARY KEY (contact_planning_search_id);

--
-- Name: contact_plans contact_plans_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plans
    ADD CONSTRAINT contact_plans_pkey PRIMARY KEY (contact_plan_id);

--
-- Name: contact_plans contact_plans_scope_uniq; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plans
    ADD CONSTRAINT contact_plans_scope_uniq UNIQUE (organization_id, mission_id, contact_plan_id);

--
-- Name: contact_requirement_occurrences contact_requirement_occurrences_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_occurrences
    ADD CONSTRAINT contact_requirement_occurrences_pkey PRIMARY KEY (contact_requirement_occurrence_id);

--
-- Name: contact_requirement_template_versions contact_requirement_template_versions_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_template_versions
    ADD CONSTRAINT contact_requirement_template_versions_pkey PRIMARY KEY (contact_requirement_template_version_id);

--
-- Name: contact_requirement_template_versions contact_requirement_template_versions_scope_uniq; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_template_versions
    ADD CONSTRAINT contact_requirement_template_versions_scope_uniq UNIQUE (organization_id, mission_id, contact_requirement_template_id, version);

--
-- Name: contact_requirement_templates contact_requirement_templates_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_templates
    ADD CONSTRAINT contact_requirement_templates_pkey PRIMARY KEY (contact_requirement_template_id);

--
-- Name: contact_requirement_templates contact_requirement_templates_scope_uniq; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_templates
    ADD CONSTRAINT contact_requirement_templates_scope_uniq UNIQUE (organization_id, mission_id, contact_requirement_template_id);

--
-- Name: contact_requirement_versions contact_requirement_versions_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_versions
    ADD CONSTRAINT contact_requirement_versions_pkey PRIMARY KEY (contact_requirement_version_id);

--
-- Name: contact_requirement_versions contact_requirement_versions_scope_uniq; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_versions
    ADD CONSTRAINT contact_requirement_versions_scope_uniq UNIQUE (organization_id, mission_id, contact_requirement_id, version);

--
-- Name: contact_requirements contact_requirements_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirements
    ADD CONSTRAINT contact_requirements_pkey PRIMARY KEY (contact_requirement_id);

--
-- Name: contact_requirements contact_requirements_scope_uniq; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirements
    ADD CONSTRAINT contact_requirements_scope_uniq UNIQUE (organization_id, mission_id, contact_requirement_id);

--
-- Name: fleet_automation_actions fleet_automation_actions_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_automation_actions
    ADD CONSTRAINT fleet_automation_actions_pkey PRIMARY KEY (fleet_automation_action_id);

--
-- Name: fleet_planning_decisions fleet_planning_decisions_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_decisions
    ADD CONSTRAINT fleet_planning_decisions_pkey PRIMARY KEY (fleet_planning_decision_id);

--
-- Name: fleet_planning_policies fleet_planning_policies_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_policies
    ADD CONSTRAINT fleet_planning_policies_pkey PRIMARY KEY (fleet_planning_policy_id);

--
-- Name: fleet_planning_policies fleet_planning_policies_scope_uniq; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_policies
    ADD CONSTRAINT fleet_planning_policies_scope_uniq UNIQUE (organization_id, mission_id, fleet_planning_policy_id);

--
-- Name: fleet_planning_policy_approvals fleet_planning_policy_approvals_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_policy_approvals
    ADD CONSTRAINT fleet_planning_policy_approvals_pkey PRIMARY KEY (fleet_planning_policy_approval_id);

--
-- Name: fleet_planning_policy_versions fleet_planning_policy_versions_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_policy_versions
    ADD CONSTRAINT fleet_planning_policy_versions_pkey PRIMARY KEY (fleet_planning_policy_version_id);

--
-- Name: fleet_planning_policy_versions fleet_planning_policy_versions_scope_uniq; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_policy_versions
    ADD CONSTRAINT fleet_planning_policy_versions_scope_uniq UNIQUE (organization_id, mission_id, fleet_planning_policy_id, version);

--
-- Name: fleet_planning_run_requirement_refs fleet_planning_run_requirement_refs_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_run_requirement_refs
    ADD CONSTRAINT fleet_planning_run_requirement_refs_pkey PRIMARY KEY (fleet_planning_run_requirement_ref_id);

--
-- Name: fleet_planning_runs fleet_planning_runs_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_runs
    ADD CONSTRAINT fleet_planning_runs_pkey PRIMARY KEY (fleet_planning_run_id);

--
-- Name: fleet_planning_score_documents fleet_planning_score_documents_pkey; Type: CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_score_documents
    ADD CONSTRAINT fleet_planning_score_documents_pkey PRIMARY KEY (mission_id, score_document_sha256);

--
-- Name: automation_grant_decisions_grant_index; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX automation_grant_decisions_grant_index ON contact_planning.automation_grant_decisions USING btree (organization_id, mission_id, automation_grant_id);

--
-- Name: automation_grant_operations_scope_index; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX automation_grant_operations_scope_index ON contact_planning.automation_grant_operations USING btree (organization_id, mission_id, operation_id);

--
-- Name: automation_grants_mission_state_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX automation_grants_mission_state_idx ON contact_planning.automation_grants USING btree (organization_id, mission_id, lifecycle_state, valid_until);

--
-- Name: automation_grants_one_active_per_service_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX automation_grants_one_active_per_service_idx ON contact_planning.automation_grants USING btree (organization_id, mission_id, service_identity_id) WHERE ((lifecycle_state)::text = ANY (ARRAY[('active'::character varying)::text, ('suspended'::character varying)::text]));

--
-- Name: automation_grants_replaces_index; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX automation_grants_replaces_index ON contact_planning.automation_grants USING btree (organization_id, mission_id, replaces_grant_id);

--
-- Name: automation_grants_state_index; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX automation_grants_state_index ON contact_planning.automation_grants USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: contact_opportunity_snapshots_contact_planning_run_id_index; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_opportunity_snapshots_contact_planning_run_id_index ON contact_planning.contact_opportunity_snapshots USING btree (contact_planning_run_id);

--
-- Name: contact_opportunity_snapshots_content_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_opportunity_snapshots_content_idx ON contact_planning.contact_opportunity_snapshots USING btree (contact_planning_search_id, provider_opportunity_ref, content_sha256);

--
-- Name: contact_opportunity_snapshots_requirement_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_opportunity_snapshots_requirement_idx ON contact_planning.contact_opportunity_snapshots USING btree (organization_id, mission_id, contact_requirement_id, starts_at);

--
-- Name: contact_plan_approvals_version_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_plan_approvals_version_idx ON contact_planning.contact_plan_approvals USING btree (contact_plan_id, contact_plan_version);

--
-- Name: contact_plan_execution_items_idempotency_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_plan_execution_items_idempotency_idx ON contact_planning.contact_plan_execution_items USING btree (mission_id, idempotency_key);

--
-- Name: contact_plan_execution_items_selection_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_plan_execution_items_selection_idx ON contact_planning.contact_plan_execution_items USING btree (contact_plan_id, contact_plan_version, contact_opportunity_snapshot_id);

--
-- Name: contact_plan_execution_items_state_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_plan_execution_items_state_idx ON contact_planning.contact_plan_execution_items USING btree (organization_id, mission_id, lifecycle_state, updated_at);

--
-- Name: contact_plan_operations_scope_index; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_plan_operations_scope_index ON contact_planning.contact_plan_operations USING btree (organization_id, mission_id, operation_id);

--
-- Name: contact_plan_opportunity_refs_identity_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_plan_opportunity_refs_identity_idx ON contact_planning.contact_plan_opportunity_refs USING btree (contact_plan_id, contact_plan_version, contact_opportunity_snapshot_id);

--
-- Name: contact_plan_requirement_refs_identity_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_plan_requirement_refs_identity_idx ON contact_planning.contact_plan_requirement_refs USING btree (contact_plan_id, contact_plan_version, contact_requirement_id);

--
-- Name: contact_plan_run_refs_identity_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_plan_run_refs_identity_idx ON contact_planning.contact_plan_run_refs USING btree (contact_plan_id, contact_plan_version, contact_planning_run_id);

--
-- Name: contact_plan_submissions_round_index; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_plan_submissions_round_index ON contact_planning.contact_plan_submissions USING btree (organization_id, mission_id, contact_plan_id, round);

--
-- Name: contact_planning_runs_requirement_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_planning_runs_requirement_idx ON contact_planning.contact_planning_runs USING btree (organization_id, mission_id, contact_requirement_id, started_at);

--
-- Name: contact_planning_searches_mission_outcome_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_planning_searches_mission_outcome_idx ON contact_planning.contact_planning_searches USING btree (organization_id, mission_id, outcome);

--
-- Name: contact_planning_searches_route_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_planning_searches_route_idx ON contact_planning.contact_planning_searches USING btree (contact_planning_run_id, route_key);

--
-- Name: contact_plans_mission_operation_id_index; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_plans_mission_operation_id_index ON contact_planning.contact_plans USING btree (mission_id, operation_id) WHERE (operation_id IS NOT NULL);

--
-- Name: contact_plans_mission_state_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_plans_mission_state_idx ON contact_planning.contact_plans USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: contact_requirement_occurrences_horizon_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_requirement_occurrences_horizon_idx ON contact_planning.contact_requirement_occurrences USING btree (organization_id, mission_id, occurrence_at, generation_state);

--
-- Name: contact_requirement_occurrences_spacecraft_identity_uniq; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX contact_requirement_occurrences_spacecraft_identity_uniq ON contact_planning.contact_requirement_occurrences USING btree (organization_id, mission_id, contact_requirement_template_id, contact_requirement_template_version, occurrence_at, spacecraft_id);

--
-- Name: contact_requirement_template_versions_spacecraft_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_requirement_template_versions_spacecraft_idx ON contact_planning.contact_requirement_template_versions USING btree (organization_id, mission_id, spacecraft_id) WHERE (spacecraft_id IS NOT NULL);

--
-- Name: contact_requirement_templates_mission_state_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_requirement_templates_mission_state_idx ON contact_planning.contact_requirement_templates USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: contact_requirement_versions_mission_horizon_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_requirement_versions_mission_horizon_idx ON contact_planning.contact_requirement_versions USING btree (organization_id, mission_id, earliest_start, latest_end) WHERE (earliest_start IS NOT NULL);

--
-- Name: contact_requirement_versions_requirement_version_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_requirement_versions_requirement_version_idx ON contact_planning.contact_requirement_versions USING btree (contact_requirement_id, version);

--
-- Name: contact_requirement_versions_spacecraft_horizon_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_requirement_versions_spacecraft_horizon_idx ON contact_planning.contact_requirement_versions USING btree (spacecraft_id, organization_id, mission_id, earliest_start, latest_end);

--
-- Name: contact_requirements_active_mission_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_requirements_active_mission_idx ON contact_planning.contact_requirements USING btree (organization_id, mission_id) WHERE ((lifecycle_state)::text = 'active'::text);

--
-- Name: contact_requirements_inactive_mission_state_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX contact_requirements_inactive_mission_state_idx ON contact_planning.contact_requirements USING btree (organization_id, mission_id, lifecycle_state) WHERE ((lifecycle_state)::text <> 'active'::text);

--
-- Name: fleet_automation_actions_idempotency_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX fleet_automation_actions_idempotency_idx ON contact_planning.fleet_automation_actions USING btree (idempotency_key);

--
-- Name: fleet_automation_actions_run_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX fleet_automation_actions_run_idx ON contact_planning.fleet_automation_actions USING btree (organization_id, mission_id, fleet_planning_run_id, action);

--
-- Name: fleet_planning_decisions_mission_id_score_document_sha256_index; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX fleet_planning_decisions_mission_id_score_document_sha256_index ON contact_planning.fleet_planning_decisions USING btree (mission_id, score_document_sha256);

--
-- Name: fleet_planning_decisions_review_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX fleet_planning_decisions_review_idx ON contact_planning.fleet_planning_decisions USING btree (organization_id, mission_id, disposition, score);

--
-- Name: fleet_planning_decisions_snapshot_uniq; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX fleet_planning_decisions_snapshot_uniq ON contact_planning.fleet_planning_decisions USING btree (fleet_planning_run_id, contact_opportunity_snapshot_id);

--
-- Name: fleet_planning_policies_mission_uniq; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX fleet_planning_policies_mission_uniq ON contact_planning.fleet_planning_policies USING btree (organization_id, mission_id);

--
-- Name: fleet_planning_policy_approvals_version_uniq; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX fleet_planning_policy_approvals_version_uniq ON contact_planning.fleet_planning_policy_approvals USING btree (organization_id, mission_id, fleet_planning_policy_id, fleet_planning_policy_version);

--
-- Name: fleet_planning_run_requirement_refs_input_uniq; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX fleet_planning_run_requirement_refs_input_uniq ON contact_planning.fleet_planning_run_requirement_refs USING btree (fleet_planning_run_id, contact_requirement_id, contact_requirement_version);

--
-- Name: fleet_planning_run_requirement_refs_progress_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX fleet_planning_run_requirement_refs_progress_idx ON contact_planning.fleet_planning_run_requirement_refs USING btree (organization_id, mission_id, input_state, result_state);

--
-- Name: fleet_planning_runs_mission_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX fleet_planning_runs_mission_idx ON contact_planning.fleet_planning_runs USING btree (organization_id, mission_id, inserted_at);

--
-- Name: fleet_planning_runs_mission_operation_id_index; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE UNIQUE INDEX fleet_planning_runs_mission_operation_id_index ON contact_planning.fleet_planning_runs USING btree (mission_id, operation_id) WHERE (operation_id IS NOT NULL);

--
-- Name: fleet_planning_runs_progress_idx; Type: INDEX; Schema: contact_planning; Owner: -
--

CREATE INDEX fleet_planning_runs_progress_idx ON contact_planning.fleet_planning_runs USING btree (organization_id, mission_id, lifecycle_state, phase);

--
-- Name: automation_grant_decisions automation_grant_decisions_append_only_rows; Type: TRIGGER; Schema: contact_planning; Owner: -
--

CREATE TRIGGER automation_grant_decisions_append_only_rows BEFORE DELETE OR UPDATE ON contact_planning.automation_grant_decisions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: automation_grant_decisions automation_grant_decisions_append_only_truncate; Type: TRIGGER; Schema: contact_planning; Owner: -
--

CREATE TRIGGER automation_grant_decisions_append_only_truncate BEFORE TRUNCATE ON contact_planning.automation_grant_decisions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: contact_plan_approvals contact_plan_approvals_append_only_rows; Type: TRIGGER; Schema: contact_planning; Owner: -
--

CREATE TRIGGER contact_plan_approvals_append_only_rows BEFORE DELETE OR UPDATE ON contact_planning.contact_plan_approvals FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: contact_plan_approvals contact_plan_approvals_append_only_truncate; Type: TRIGGER; Schema: contact_planning; Owner: -
--

CREATE TRIGGER contact_plan_approvals_append_only_truncate BEFORE TRUNCATE ON contact_planning.contact_plan_approvals FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: contact_plan_submissions contact_plan_submissions_append_only_rows; Type: TRIGGER; Schema: contact_planning; Owner: -
--

CREATE TRIGGER contact_plan_submissions_append_only_rows BEFORE DELETE OR UPDATE ON contact_planning.contact_plan_submissions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: contact_plan_submissions contact_plan_submissions_append_only_truncate; Type: TRIGGER; Schema: contact_planning; Owner: -
--

CREATE TRIGGER contact_plan_submissions_append_only_truncate BEFORE TRUNCATE ON contact_planning.contact_plan_submissions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: fleet_planning_policy_approvals fleet_planning_policy_approvals_append_only_rows; Type: TRIGGER; Schema: contact_planning; Owner: -
--

CREATE TRIGGER fleet_planning_policy_approvals_append_only_rows BEFORE DELETE OR UPDATE ON contact_planning.fleet_planning_policy_approvals FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: fleet_planning_policy_approvals fleet_planning_policy_approvals_append_only_truncate; Type: TRIGGER; Schema: contact_planning; Owner: -
--

CREATE TRIGGER fleet_planning_policy_approvals_append_only_truncate BEFORE TRUNCATE ON contact_planning.fleet_planning_policy_approvals FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: automation_grants automation_grants_mission_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.automation_grants
    ADD CONSTRAINT automation_grants_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: automation_grants automation_grants_policy_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.automation_grants
    ADD CONSTRAINT automation_grants_policy_version_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id, fleet_planning_policy_version) REFERENCES contact_planning.fleet_planning_policy_versions(organization_id, mission_id, fleet_planning_policy_id, version);

--
-- Name: automation_grants automation_grants_service_identity_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.automation_grants
    ADD CONSTRAINT automation_grants_service_identity_fk FOREIGN KEY (service_identity_id) REFERENCES platform.service_identities(service_identity_id);

--
-- Name: contact_opportunity_snapshots contact_opportunity_snapshots_requirement_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_opportunity_snapshots
    ADD CONSTRAINT contact_opportunity_snapshots_requirement_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, contact_requirement_version) REFERENCES contact_planning.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

--
-- Name: contact_opportunity_snapshots contact_opportunity_snapshots_run_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_opportunity_snapshots
    ADD CONSTRAINT contact_opportunity_snapshots_run_fk FOREIGN KEY (contact_planning_run_id) REFERENCES contact_planning.contact_planning_runs(contact_planning_run_id);

--
-- Name: contact_opportunity_snapshots contact_opportunity_snapshots_search_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_opportunity_snapshots
    ADD CONSTRAINT contact_opportunity_snapshots_search_fk FOREIGN KEY (contact_planning_search_id) REFERENCES contact_planning.contact_planning_searches(contact_planning_search_id);

--
-- Name: contact_plan_approvals contact_plan_approvals_automation_grant_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_approvals
    ADD CONSTRAINT contact_plan_approvals_automation_grant_fk FOREIGN KEY (automation_grant_id) REFERENCES contact_planning.automation_grants(automation_grant_id);

--
-- Name: contact_plan_approvals contact_plan_approvals_plan_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_approvals
    ADD CONSTRAINT contact_plan_approvals_plan_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES contact_planning.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_plan_execution_items contact_plan_execution_items_plan_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_execution_items
    ADD CONSTRAINT contact_plan_execution_items_plan_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES contact_planning.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_plan_execution_items contact_plan_execution_items_reservation_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_execution_items
    ADD CONSTRAINT contact_plan_execution_items_reservation_fk FOREIGN KEY (provider_reservation_id) REFERENCES contacts.provider_reservations(provider_reservation_id);

--
-- Name: contact_plan_execution_items contact_plan_execution_items_snapshot_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_execution_items
    ADD CONSTRAINT contact_plan_execution_items_snapshot_fk FOREIGN KEY (contact_opportunity_snapshot_id) REFERENCES contact_planning.contact_opportunity_snapshots(contact_opportunity_snapshot_id);

--
-- Name: contact_plan_opportunity_refs contact_plan_opportunity_refs_plan_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_opportunity_refs
    ADD CONSTRAINT contact_plan_opportunity_refs_plan_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES contact_planning.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_plan_opportunity_refs contact_plan_opportunity_refs_snapshot_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_opportunity_refs
    ADD CONSTRAINT contact_plan_opportunity_refs_snapshot_fk FOREIGN KEY (contact_opportunity_snapshot_id) REFERENCES contact_planning.contact_opportunity_snapshots(contact_opportunity_snapshot_id);

--
-- Name: contact_plan_requirement_refs contact_plan_requirement_refs_plan_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_requirement_refs
    ADD CONSTRAINT contact_plan_requirement_refs_plan_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES contact_planning.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_plan_requirement_refs contact_plan_requirement_refs_requirement_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_requirement_refs
    ADD CONSTRAINT contact_plan_requirement_refs_requirement_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, contact_requirement_version) REFERENCES contact_planning.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

--
-- Name: contact_plan_run_refs contact_plan_run_refs_plan_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_run_refs
    ADD CONSTRAINT contact_plan_run_refs_plan_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES contact_planning.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_plan_run_refs contact_plan_run_refs_run_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_run_refs
    ADD CONSTRAINT contact_plan_run_refs_run_fk FOREIGN KEY (contact_planning_run_id) REFERENCES contact_planning.contact_planning_runs(contact_planning_run_id);

--
-- Name: contact_plan_versions contact_plan_versions_plan_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plan_versions
    ADD CONSTRAINT contact_plan_versions_plan_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id) REFERENCES contact_planning.contact_plans(organization_id, mission_id, contact_plan_id);

--
-- Name: contact_planning_runs contact_planning_runs_requirement_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_planning_runs
    ADD CONSTRAINT contact_planning_runs_requirement_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, contact_requirement_version) REFERENCES contact_planning.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

--
-- Name: contact_planning_searches contact_planning_searches_run_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_planning_searches
    ADD CONSTRAINT contact_planning_searches_run_fk FOREIGN KEY (contact_planning_run_id) REFERENCES contact_planning.contact_planning_runs(contact_planning_run_id);

--
-- Name: contact_plans contact_plans_approved_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plans
    ADD CONSTRAINT contact_plans_approved_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, approved_version) REFERENCES contact_planning.contact_plan_versions(organization_id, mission_id, contact_plan_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: contact_plans contact_plans_current_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plans
    ADD CONSTRAINT contact_plans_current_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, current_version) REFERENCES contact_planning.contact_plan_versions(organization_id, mission_id, contact_plan_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: contact_plans contact_plans_mission_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_plans
    ADD CONSTRAINT contact_plans_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: contact_requirement_occurrences contact_requirement_occurrences_requirement_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_occurrences
    ADD CONSTRAINT contact_requirement_occurrences_requirement_version_fk FOREIGN KEY (organization_id, mission_id, generated_contact_requirement_id, generated_contact_requirement_version) REFERENCES contact_planning.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

--
-- Name: contact_requirement_occurrences contact_requirement_occurrences_spacecraft_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_occurrences
    ADD CONSTRAINT contact_requirement_occurrences_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES fleet.mission_spacecraft(organization_id, mission_id, spacecraft_id);

--
-- Name: contact_requirement_occurrences contact_requirement_occurrences_template_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_occurrences
    ADD CONSTRAINT contact_requirement_occurrences_template_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_template_id, contact_requirement_template_version) REFERENCES contact_planning.contact_requirement_template_versions(organization_id, mission_id, contact_requirement_template_id, version);

--
-- Name: contact_requirement_template_versions contact_requirement_template_versions_spacecraft_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_template_versions
    ADD CONSTRAINT contact_requirement_template_versions_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES fleet.mission_spacecraft(organization_id, mission_id, spacecraft_id);

--
-- Name: contact_requirement_template_versions contact_requirement_template_versions_template_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_template_versions
    ADD CONSTRAINT contact_requirement_template_versions_template_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_template_id) REFERENCES contact_planning.contact_requirement_templates(organization_id, mission_id, contact_requirement_template_id);

--
-- Name: contact_requirement_templates contact_requirement_templates_current_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_templates
    ADD CONSTRAINT contact_requirement_templates_current_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_template_id, current_version) REFERENCES contact_planning.contact_requirement_template_versions(organization_id, mission_id, contact_requirement_template_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: contact_requirement_templates contact_requirement_templates_mission_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_templates
    ADD CONSTRAINT contact_requirement_templates_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: contact_requirement_versions contact_requirement_versions_requirement_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_versions
    ADD CONSTRAINT contact_requirement_versions_requirement_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id) REFERENCES contact_planning.contact_requirements(organization_id, mission_id, contact_requirement_id);

--
-- Name: contact_requirement_versions contact_requirement_versions_spacecraft_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirement_versions
    ADD CONSTRAINT contact_requirement_versions_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES fleet.mission_spacecraft(organization_id, mission_id, spacecraft_id);

--
-- Name: contact_requirements contact_requirements_current_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirements
    ADD CONSTRAINT contact_requirements_current_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, current_version) REFERENCES contact_planning.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: contact_requirements contact_requirements_mission_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.contact_requirements
    ADD CONSTRAINT contact_requirements_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: fleet_automation_actions fleet_automation_actions_grant_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_automation_actions
    ADD CONSTRAINT fleet_automation_actions_grant_fk FOREIGN KEY (automation_grant_id) REFERENCES contact_planning.automation_grants(automation_grant_id);

--
-- Name: fleet_automation_actions fleet_automation_actions_plan_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_automation_actions
    ADD CONSTRAINT fleet_automation_actions_plan_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES contact_planning.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: fleet_automation_actions fleet_automation_actions_run_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_automation_actions
    ADD CONSTRAINT fleet_automation_actions_run_fk FOREIGN KEY (fleet_planning_run_id) REFERENCES contact_planning.fleet_planning_runs(fleet_planning_run_id);

--
-- Name: fleet_planning_decisions fleet_planning_decisions_run_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_decisions
    ADD CONSTRAINT fleet_planning_decisions_run_fk FOREIGN KEY (fleet_planning_run_id) REFERENCES contact_planning.fleet_planning_runs(fleet_planning_run_id);

--
-- Name: fleet_planning_decisions fleet_planning_decisions_score_document_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_decisions
    ADD CONSTRAINT fleet_planning_decisions_score_document_fk FOREIGN KEY (mission_id, score_document_sha256) REFERENCES contact_planning.fleet_planning_score_documents(mission_id, score_document_sha256) ON DELETE RESTRICT;

--
-- Name: fleet_planning_decisions fleet_planning_decisions_snapshot_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_decisions
    ADD CONSTRAINT fleet_planning_decisions_snapshot_fk FOREIGN KEY (contact_opportunity_snapshot_id) REFERENCES contact_planning.contact_opportunity_snapshots(contact_opportunity_snapshot_id);

--
-- Name: fleet_planning_policies fleet_planning_policies_active_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_policies
    ADD CONSTRAINT fleet_planning_policies_active_version_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id, active_version) REFERENCES contact_planning.fleet_planning_policy_versions(organization_id, mission_id, fleet_planning_policy_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: fleet_planning_policies fleet_planning_policies_current_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_policies
    ADD CONSTRAINT fleet_planning_policies_current_version_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id, current_version) REFERENCES contact_planning.fleet_planning_policy_versions(organization_id, mission_id, fleet_planning_policy_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: fleet_planning_policies fleet_planning_policies_mission_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_policies
    ADD CONSTRAINT fleet_planning_policies_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: fleet_planning_policy_approvals fleet_planning_policy_approvals_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_policy_approvals
    ADD CONSTRAINT fleet_planning_policy_approvals_version_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id, fleet_planning_policy_version) REFERENCES contact_planning.fleet_planning_policy_versions(organization_id, mission_id, fleet_planning_policy_id, version);

--
-- Name: fleet_planning_policy_versions fleet_planning_policy_versions_policy_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_policy_versions
    ADD CONSTRAINT fleet_planning_policy_versions_policy_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id) REFERENCES contact_planning.fleet_planning_policies(organization_id, mission_id, fleet_planning_policy_id);

--
-- Name: fleet_planning_run_requirement_refs fleet_planning_run_requirement_refs_planning_run_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_run_requirement_refs
    ADD CONSTRAINT fleet_planning_run_requirement_refs_planning_run_fk FOREIGN KEY (contact_planning_run_id) REFERENCES contact_planning.contact_planning_runs(contact_planning_run_id);

--
-- Name: fleet_planning_run_requirement_refs fleet_planning_run_requirement_refs_requirement_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_run_requirement_refs
    ADD CONSTRAINT fleet_planning_run_requirement_refs_requirement_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, contact_requirement_version) REFERENCES contact_planning.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

--
-- Name: fleet_planning_run_requirement_refs fleet_planning_run_requirement_refs_run_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_run_requirement_refs
    ADD CONSTRAINT fleet_planning_run_requirement_refs_run_fk FOREIGN KEY (fleet_planning_run_id) REFERENCES contact_planning.fleet_planning_runs(fleet_planning_run_id);

--
-- Name: fleet_planning_runs fleet_planning_runs_candidate_plan_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_runs
    ADD CONSTRAINT fleet_planning_runs_candidate_plan_fk FOREIGN KEY (organization_id, mission_id, candidate_contact_plan_id, candidate_contact_plan_version) REFERENCES contact_planning.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: fleet_planning_runs fleet_planning_runs_policy_version_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_runs
    ADD CONSTRAINT fleet_planning_runs_policy_version_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id, fleet_planning_policy_version) REFERENCES contact_planning.fleet_planning_policy_versions(organization_id, mission_id, fleet_planning_policy_id, version);

--
-- Name: fleet_planning_runs fleet_planning_runs_source_plan_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_runs
    ADD CONSTRAINT fleet_planning_runs_source_plan_fk FOREIGN KEY (organization_id, mission_id, source_contact_plan_id, source_contact_plan_version) REFERENCES contact_planning.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: fleet_planning_runs fleet_planning_runs_source_run_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_runs
    ADD CONSTRAINT fleet_planning_runs_source_run_fk FOREIGN KEY (source_fleet_planning_run_id) REFERENCES contact_planning.fleet_planning_runs(fleet_planning_run_id);

--
-- Name: fleet_planning_score_documents fleet_planning_score_documents_mission_fk; Type: FK CONSTRAINT; Schema: contact_planning; Owner: -
--

ALTER TABLE ONLY contact_planning.fleet_planning_score_documents
    ADD CONSTRAINT fleet_planning_score_documents_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- PostgreSQL database dump complete
--

--
-- Foreign keys of earlier areas' tables onto this area's tables
--

ALTER TABLE ONLY contacts.provider_reservations
    ADD CONSTRAINT provider_reservations_contact_plan_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES contact_planning.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

ALTER TABLE ONLY contacts.provider_reservations
    ADD CONSTRAINT provider_reservations_contact_requirement_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, contact_requirement_version) REFERENCES contact_planning.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

ALTER TABLE ONLY contacts.provider_reservations
    ADD CONSTRAINT provider_reservations_opportunity_snapshot_fk FOREIGN KEY (contact_opportunity_snapshot_id) REFERENCES contact_planning.contact_opportunity_snapshots(contact_opportunity_snapshot_id);

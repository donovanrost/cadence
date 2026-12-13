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
-- Name: control; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA control;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: activation_executions; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.activation_executions (
    activation_execution_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    executor_actor_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    activation_id character varying(255) COLLATE pg_catalog."C",
    generation bigint,
    binding_set_content_sha256 character varying(255) NOT NULL,
    error_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT activation_executions_status_check CHECK ((status IN ('in_progress', 'succeeded', 'failed')))
);

--
-- Name: booking_resolutions; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.booking_resolutions (
    booking_resolution_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_version integer NOT NULL,
    contact_plan_execution_item_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_reservation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_contact_ref character varying(255),
    scheduled_contact_id character varying(255) COLLATE pg_catalog."C",
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    ground_station_ref character varying(255),
    provider_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    starts_at timestamp without time zone NOT NULL,
    ends_at timestamp without time zone NOT NULL,
    action character varying(255) NOT NULL,
    outcome character varying(255) NOT NULL,
    provider_reference character varying(255),
    note text NOT NULL,
    actor_document jsonb NOT NULL,
    provider_answer_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    conflict character varying(255),
    conflict_state character varying(255),
    conflict_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    conflict_raised_at timestamp without time zone,
    conflict_acknowledged_at timestamp without time zone,
    conflict_acknowledged_by jsonb,
    conflict_resolved_at timestamp without time zone,
    conflict_resolved_by jsonb,
    conflict_resolution_action character varying(255),
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: command_approvals; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.command_approvals (
    command_approval_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    decision character varying(255) NOT NULL,
    decided_by_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    decided_at timestamp without time zone NOT NULL,
    reason text,
    metadata_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    subject_digest character varying(255) NOT NULL,
    separated_from character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    admin_mode boolean NOT NULL,
    CONSTRAINT command_approvals_decision_check CHECK ((decision IN ('approved', 'rejected', 'not_required'))),
    CONSTRAINT command_approvals_subject_digest_check CHECK (((subject_digest)::text ~ '^[0-9a-f]{64}$'::text))
);

--
-- Name: command_drafts; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.command_drafts (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision integer NOT NULL,
    document jsonb NOT NULL,
    catalog_revision_id character varying(255) COLLATE pg_catalog."C",
    saved_at timestamp without time zone NOT NULL
);

--
-- Name: command_group_events; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.command_group_events (
    event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_group_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    kind character varying(255) NOT NULL,
    actor_document jsonb,
    at timestamp without time zone NOT NULL,
    payload_document jsonb DEFAULT '{}'::jsonb NOT NULL
);

--
-- Name: command_groups; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.command_groups (
    command_group_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    state character varying(255) NOT NULL,
    title character varying(255) NOT NULL,
    log_entry text,
    requested_by_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    requested_at timestamp without time zone NOT NULL,
    requested_approver_user_id character varying(255) COLLATE pg_catalog."C",
    operation_id character varying(255) COLLATE pg_catalog."C",
    sent_back_from character varying(255),
    target_query_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    targets_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    resolved_at timestamp without time zone NOT NULL,
    commands_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    release_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    basis_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    policy_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    preflight_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    member_count integer NOT NULL,
    decided_by_document jsonb,
    decided_at timestamp without time zone,
    decision_document jsonb,
    aborted_by_document jsonb,
    aborted_at timestamp without time zone,
    abort_reason text,
    abort_result_document jsonb,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: command_queue_entries; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.command_queue_entries (
    command_queue_entry_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255) NOT NULL,
    queue_lane_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    priority integer DEFAULT 3 NOT NULL,
    queue_sequence bigint NOT NULL,
    not_before timestamp without time zone,
    expires_at timestamp without time zone,
    lifecycle_state character varying(255) NOT NULL,
    enqueued_by_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    enqueued_at timestamp without time zone NOT NULL,
    metadata_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    active_release_attempt_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: command_release_attempts; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.command_release_attempts (
    command_release_attempt_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_queue_entry_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255) NOT NULL,
    realized_contact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    path_id character varying(255) COLLATE pg_catalog."C",
    transport_binding_id character varying(255) COLLATE pg_catalog."C",
    mission_model_revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_name character varying(255),
    layout_kind character varying(255),
    preferred_uplink_service character varying(255),
    apid integer,
    service_type integer,
    service_subtype integer,
    opcode_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    encoded_binary_base64 text,
    encoded_size_bytes integer,
    lifecycle_state character varying(255) NOT NULL,
    failure_reason text,
    released_by_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    attempted_at timestamp without time zone NOT NULL,
    released_at timestamp without time zone,
    metadata_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    verification_state character varying(255),
    resolution_evidence jsonb DEFAULT '{}'::jsonb NOT NULL
);

--
-- Name: command_requests; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.command_requests (
    command_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255) NOT NULL,
    mission_model_revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_name character varying(255) NOT NULL,
    command_display_name character varying(255),
    lifecycle_state character varying(255) NOT NULL,
    priority integer DEFAULT 3 NOT NULL,
    not_before timestamp without time zone,
    expires_at timestamp without time zone,
    requested_by_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    argument_values_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    resolved_argument_values_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    significance character varying(255),
    critical boolean DEFAULT false NOT NULL,
    hazardous boolean DEFAULT false NOT NULL,
    subsystem character varying(255),
    group_name character varying(255),
    preferred_uplink_service character varying(255),
    release_policy_hint character varying(255),
    apid integer,
    service_type integer,
    service_subtype integer,
    opcode_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    requested_at timestamp without time zone NOT NULL,
    metadata_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    verification_state character varying(255),
    command_group_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    group_target_index integer NOT NULL,
    group_position integer NOT NULL
);

--
-- Name: command_verifier_instances; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.command_verifier_instances (
    command_verifier_instance_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_release_attempt_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255) NOT NULL,
    mission_model_revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    command_name character varying(255),
    verifier_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    verifier_name character varying(255) NOT NULL,
    phase character varying(255) NOT NULL,
    severity character varying(255),
    success_criteria_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    failure_criteria_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    delay_until timestamp without time zone,
    timeout_at timestamp without time zone,
    lifecycle_state character varying(255) NOT NULL,
    matched_record_id character varying(255) COLLATE pg_catalog."C",
    matched_at timestamp without time zone,
    failure_reason text,
    metadata_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    matched_record_kind character varying(255)
);

--
-- Name: contact_actions; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.contact_actions (
    contact_action_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    scheduled_contact_id character varying(255) COLLATE pg_catalog."C",
    realized_contact_id character varying(255) COLLATE pg_catalog."C",
    action_kind character varying(255) NOT NULL,
    reason character varying(255),
    actor_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    occurred_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: contact_pass_results; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.contact_pass_results (
    provider_reservation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    scheduled_contact_id character varying(255) COLLATE pg_catalog."C",
    realized_contact_id character varying(255) COLLATE pg_catalog."C",
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    ground_station_ref character varying(255),
    antenna_ref character varying(255),
    contact_plan_id character varying(255) COLLATE pg_catalog."C",
    contact_plan_version integer,
    planned_aos timestamp without time zone NOT NULL,
    planned_los timestamp without time zone NOT NULL,
    actual_aos timestamp without time zone,
    actual_los timestamp without time zone,
    planned_seconds integer NOT NULL,
    flown_seconds integer,
    planned_bytes bigint,
    provider_bytes bigint,
    provider_frames bigint,
    provider_packets bigint,
    received_bytes bigint,
    received_frames bigint,
    observations jsonb DEFAULT '{}'::jsonb NOT NULL,
    outcome character varying(255) NOT NULL,
    cause character varying(255),
    cause_source character varying(255),
    owner character varying(255) DEFAULT 'unknown'::character varying NOT NULL,
    disputable boolean DEFAULT false NOT NULL,
    provider_reported_at timestamp without time zone,
    provider_revision integer,
    closed_at timestamp without time zone,
    result_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_pass_results_outcome_check CHECK ((outcome IN ('realized', 'partial', 'missed', 'failed', 'canceled', 'pending_report'))),
    CONSTRAINT contact_pass_results_owner_check CHECK ((owner IN ('provider', 'us', 'weather', 'unknown')))
);

--
-- Name: contact_plan_execution_items; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.contact_plan_execution_items (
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
-- Name: contact_plan_operations; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.contact_plan_operations (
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
-- Name: contact_plan_submissions; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.contact_plan_submissions (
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
-- Name: contact_schedule_operations; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.contact_schedule_operations (
    operation_id uuid NOT NULL,
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    action character varying(255) NOT NULL,
    input jsonb NOT NULL,
    reservation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    revision integer NOT NULL,
    result jsonb,
    admin_mode boolean DEFAULT false NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_schedule_operation_state CHECK (((status IN ('accepted', 'unconfirmed', 'completed', 'rejected')) AND (revision > 0) AND (action IN ('reserve', 'cancel'))))
);

--
-- Name: fleet_automation_actions; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.fleet_automation_actions (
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
-- Name: fleet_planning_decisions; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.fleet_planning_decisions (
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
-- Name: fleet_planning_run_requirement_refs; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.fleet_planning_run_requirement_refs (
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
-- Name: fleet_planning_runs; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.fleet_planning_runs (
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
-- Name: fleet_planning_score_documents; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.fleet_planning_score_documents (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    score_document_sha256 character varying(255) NOT NULL,
    score_document jsonb NOT NULL
);

--
-- Name: mission_active_binding_sets; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.mission_active_binding_sets (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    activated_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    generation bigint NOT NULL,
    binding_set_content_sha256 character varying(255),
    activation_request_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: mission_binding_set_activations; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.mission_binding_set_activations (
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    activated_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    generation bigint NOT NULL,
    binding_set_content_sha256 character varying(255),
    activation_request_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: mission_generation_receipts; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.mission_generation_receipts (
    organization_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    generation bigint NOT NULL,
    activation_id text NOT NULL COLLATE pg_catalog."C",
    binding_set_id text NOT NULL COLLATE pg_catalog."C",
    binding_set_version bigint NOT NULL,
    applied_at timestamp without time zone NOT NULL
);

--
-- Name: orbit_element_sets; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.orbit_element_sets (
    element_set_id text NOT NULL COLLATE pg_catalog."C",
    organization_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    spacecraft_id text NOT NULL COLLATE pg_catalog."C",
    format text NOT NULL,
    source text NOT NULL,
    raw text NOT NULL,
    object_name text,
    norad_id integer,
    element_set_number integer,
    epoch timestamp without time zone NOT NULL,
    mean_motion double precision NOT NULL,
    eccentricity double precision NOT NULL,
    inclination_deg double precision NOT NULL,
    raan_deg double precision NOT NULL,
    arg_perigee_deg double precision NOT NULL,
    mean_anomaly_deg double precision NOT NULL,
    bstar double precision NOT NULL,
    mean_motion_dot double precision NOT NULL,
    mean_motion_ddot double precision NOT NULL,
    content_sha256 text NOT NULL,
    received_at timestamp without time zone NOT NULL,
    created_by jsonb NOT NULL,
    CONSTRAINT orbit_element_sets_elements_check CHECK (((eccentricity >= (0)::double precision) AND (eccentricity < (1)::double precision) AND (mean_motion > (0)::double precision))),
    CONSTRAINT orbit_element_sets_format_check CHECK ((format = ANY (ARRAY['omm'::text, 'tle'::text]))),
    CONSTRAINT orbit_element_sets_source_check CHECK ((source = ANY (ARRAY['manual'::text, 'api'::text])))
);

--
-- Name: pass_prediction_states; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.pass_prediction_states (
    mission_id text NOT NULL COLLATE pg_catalog."C",
    organization_id text NOT NULL COLLATE pg_catalog."C",
    horizon_end timestamp without time zone NOT NULL,
    computed_at timestamp without time zone NOT NULL,
    unpropagated jsonb DEFAULT '{}'::jsonb NOT NULL,
    not_bracketed jsonb DEFAULT '{}'::jsonb NOT NULL,
    search_basis jsonb DEFAULT '{}'::jsonb NOT NULL
);

--
-- Name: predicted_passes; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.predicted_passes (
    predicted_pass_id text NOT NULL COLLATE pg_catalog."C",
    organization_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    spacecraft_id text NOT NULL COLLATE pg_catalog."C",
    ground_station_id text NOT NULL COLLATE pg_catalog."C",
    element_set_id text NOT NULL COLLATE pg_catalog."C",
    aos timestamp without time zone NOT NULL,
    tca timestamp without time zone NOT NULL,
    los timestamp without time zone NOT NULL,
    max_elevation_deg double precision NOT NULL,
    aos_azimuth_deg double precision,
    los_azimuth_deg double precision,
    computed_at timestamp without time zone NOT NULL,
    CONSTRAINT predicted_passes_order_check CHECK (((aos <= tca) AND (tca <= los)))
);

--
-- Name: provider_change_approvals; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.provider_change_approvals (
    provider_change_approval_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_reservation_change_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    decision character varying(255) NOT NULL,
    proposal_hash character varying(255) NOT NULL,
    policy_version integer NOT NULL,
    reason character varying(255) NOT NULL,
    actor_user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    actor_document jsonb NOT NULL,
    decided_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT provider_change_approvals_decision_check CHECK ((decision IN ('approved', 'rejected', 'acknowledged')))
);

--
-- Name: provider_ephemeris_states; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.provider_ephemeris_states (
    organization_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    provider_id text NOT NULL COLLATE pg_catalog."C",
    spacecraft_id text NOT NULL COLLATE pg_catalog."C",
    status text NOT NULL,
    element_set_id text COLLATE pg_catalog."C",
    content_sha256 text COLLATE pg_catalog."C",
    provider_spacecraft_ref text COLLATE pg_catalog."C",
    provider_version integer,
    attempts integer DEFAULT 0 NOT NULL,
    reason text,
    next_retry_at timestamp without time zone,
    updated_at timestamp without time zone NOT NULL,
    bound_provider_version integer,
    outcome_since timestamp without time zone NOT NULL,
    CONSTRAINT provider_ephemeris_states_retry CHECK ((((status <> ALL (ARRAY['failed'::text, 'not_ready'::text])) OR (next_retry_at IS NOT NULL)) AND ((status <> ALL (ARRAY['lookup'::text, 'norad_id_missing'::text])) OR (next_retry_at IS NULL) OR (provider_version < bound_provider_version)))),
    CONSTRAINT provider_ephemeris_states_status CHECK ((status = ANY (ARRAY['uploaded'::text, 'failed'::text, 'not_ready'::text, 'lookup'::text, 'norad_id_missing'::text])))
);

--
-- Name: provider_event_cursors; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.provider_event_cursors (
    provider_event_cursor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_account_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_account_version integer NOT NULL,
    environment_ref character varying(255) NOT NULL,
    channel_ref character varying(255) NOT NULL,
    stream_ref character varying(255) NOT NULL,
    cursor_document jsonb DEFAULT '{"value": null}'::jsonb NOT NULL,
    health character varying(255) DEFAULT 'unknown'::character varying NOT NULL,
    last_fetched_at timestamp without time zone,
    last_advanced_at timestamp without time zone,
    last_event_at timestamp without time zone,
    lease_owner character varying(255),
    lease_expires_at timestamp without time zone,
    consecutive_failures integer DEFAULT 0 NOT NULL,
    error_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: provider_event_inbox; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.provider_event_inbox (
    provider_event_inbox_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_account_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_account_version integer NOT NULL,
    provider_event_cursor_id character varying(255) COLLATE pg_catalog."C",
    environment_ref character varying(255) NOT NULL,
    channel_ref character varying(255) NOT NULL,
    provider_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    schema_version character varying(255),
    event_type character varying(255),
    sequence bigint,
    resource_type character varying(255),
    resource_id character varying(255) COLLATE pg_catalog."C",
    resource_revision bigint,
    request_id character varying(255) COLLATE pg_catalog."C",
    correlation_id character varying(255) COLLATE pg_catalog."C",
    client_reference character varying(255),
    provider_occurred_at timestamp without time zone,
    received_at timestamp without time zone NOT NULL,
    payload_document jsonb NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    provider_evidence_id character varying(255) COLLATE pg_catalog."C",
    processing_state character varying(255) NOT NULL,
    attempt_count integer DEFAULT 0 NOT NULL,
    last_attempted_at timestamp without time zone,
    processed_at timestamp without time zone,
    error_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    identity_collision boolean DEFAULT false NOT NULL,
    mission_id character varying(255) COLLATE pg_catalog."C",
    provider_id character varying(255) COLLATE pg_catalog."C",
    provider_reservation_id character varying(255) COLLATE pg_catalog."C",
    scheduled_contact_id character varying(255) COLLATE pg_catalog."C",
    contact_id character varying(255) COLLATE pg_catalog."C",
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: provider_evidence; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.provider_evidence (
    provider_evidence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_account_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    storage_kind character varying(255) NOT NULL,
    schema_type character varying(255) NOT NULL,
    media_type character varying(255) NOT NULL,
    captured_at timestamp without time zone NOT NULL,
    byte_count bigint NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    document jsonb,
    external_object_ref character varying(255),
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT provider_evidence_byte_count_check CHECK ((byte_count >= 0)),
    CONSTRAINT provider_evidence_payload_check CHECK (((((storage_kind)::text = 'inline'::text) AND (document IS NOT NULL) AND (external_object_ref IS NULL)) OR (((storage_kind)::text = 'external'::text) AND (document IS NULL) AND (external_object_ref IS NOT NULL)))),
    CONSTRAINT provider_evidence_storage_kind_check CHECK ((storage_kind IN ('inline', 'external')))
);

--
-- Name: provider_reservation_changes; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.provider_reservation_changes (
    provider_reservation_change_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_reservation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_account_id character varying(255) COLLATE pg_catalog."C",
    provider_account_version integer,
    provider_revision integer NOT NULL,
    from_provider_revision integer NOT NULL,
    change_identity character varying(255) NOT NULL,
    proposal_hash character varying(255) NOT NULL,
    before_snapshot_document jsonb NOT NULL,
    after_snapshot_document jsonb NOT NULL,
    changed_fields_document jsonb NOT NULL,
    classification character varying(255) NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    policy_version integer NOT NULL,
    policy_document jsonb NOT NULL,
    decision_document jsonb NOT NULL,
    actionable boolean DEFAULT false NOT NULL,
    already_effective boolean DEFAULT false NOT NULL,
    deadline_at timestamp without time zone,
    provider_evidence_id character varying(255) COLLATE pg_catalog."C",
    decided_at timestamp without time zone,
    decided_by character varying(255),
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT provider_reservation_changes_revision_check CHECK (((provider_revision > from_provider_revision) AND (from_provider_revision > 0))),
    CONSTRAINT provider_reservation_changes_state_check CHECK ((lifecycle_state IN ('observed', 'pending_approval', 'policy_accepted', 'approved', 'rejected', 'acknowledgment_required', 'acknowledged', 'configuration_failure', 'superseded', 'apply_failed', 'expired_undecided')))
);

--
-- Name: provider_reservations; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.provider_reservations (
    provider_reservation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_profile_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_profile_version integer NOT NULL,
    scheduled_contact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_opportunity_ref character varying(255) NOT NULL,
    provider_contact_ref character varying(255),
    idempotency_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    lifecycle_state character varying(255) NOT NULL,
    provider_status character varying(255),
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_spacecraft_ref character varying(255) NOT NULL,
    source_endpoint_refs character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    path_template_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    starts_at timestamp without time zone NOT NULL,
    ends_at timestamp without time zone NOT NULL,
    request_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    response_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    last_error_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    attempt_count integer DEFAULT 0 NOT NULL,
    last_reconciled_at timestamp without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    provider_id character varying(255) COLLATE pg_catalog."C",
    provider_version integer,
    transport_id character varying(255) COLLATE pg_catalog."C",
    transport_version integer,
    service_profile_ref jsonb DEFAULT '{}'::jsonb NOT NULL,
    delivery_profile_ref jsonb DEFAULT '{}'::jsonb NOT NULL,
    delivery_descriptor_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    pass_phase character varying(255),
    delivery_state character varying(255),
    provider_account_id character varying(255) COLLATE pg_catalog."C",
    provider_account_version integer,
    provider_account_grant_id character varying(255) COLLATE pg_catalog."C",
    provider_account_grant_version integer,
    operator_review_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    provider_revision integer DEFAULT 1 NOT NULL,
    requested_snapshot_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    provider_confirmed_snapshot_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    cadence_accepted_snapshot_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    contact_requirement_id character varying(255) COLLATE pg_catalog."C",
    contact_requirement_version integer,
    contact_plan_id character varying(255) COLLATE pg_catalog."C",
    contact_plan_version integer,
    contact_opportunity_snapshot_id character varying(255) COLLATE pg_catalog."C",
    resolution_evidence jsonb DEFAULT '{}'::jsonb NOT NULL,
    next_due_at timestamp without time zone,
    CONSTRAINT provider_reservations_complete_account_binding CHECK ((((provider_account_id IS NULL) AND (provider_account_version IS NULL) AND (provider_account_grant_id IS NULL) AND (provider_account_grant_version IS NULL)) OR ((provider_account_id IS NOT NULL) AND (provider_account_version IS NOT NULL) AND (provider_account_grant_id IS NOT NULL) AND (provider_account_grant_version IS NOT NULL)))),
    CONSTRAINT provider_reservations_plan_binding_shape CHECK ((((contact_requirement_id IS NULL) AND (contact_requirement_version IS NULL) AND (contact_plan_id IS NULL) AND (contact_plan_version IS NULL) AND (contact_opportunity_snapshot_id IS NULL)) OR ((contact_requirement_id IS NOT NULL) AND (contact_requirement_version IS NOT NULL) AND (contact_plan_id IS NOT NULL) AND (contact_plan_version IS NOT NULL) AND (contact_opportunity_snapshot_id IS NOT NULL)))),
    CONSTRAINT provider_reservations_provider_revision_positive CHECK ((provider_revision > 0))
)
WITH (fillfactor='85');

--
-- Name: realized_contacts; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.realized_contacts (
    realized_contact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    scheduled_contact_id character varying(255) COLLATE pg_catalog."C",
    source_endpoint_refs character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    path_documents jsonb DEFAULT '{}'::jsonb NOT NULL,
    clock_mode character varying(255) NOT NULL,
    initial_time timestamp without time zone,
    lifecycle_state character varying(255) NOT NULL,
    realized_at timestamp without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    contact_intents character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL
);

--
-- Name: scheduled_contact_revisions; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.scheduled_contact_revisions (
    scheduled_contact_revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    scheduled_contact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision integer NOT NULL,
    provider_reservation_change_id character varying(255) COLLATE pg_catalog."C",
    snapshot_document jsonb NOT NULL,
    reason_document jsonb NOT NULL,
    created_by character varying(255) NOT NULL,
    created_at timestamp without time zone NOT NULL,
    CONSTRAINT scheduled_contact_revisions_positive CHECK ((revision > 0))
);

--
-- Name: scheduled_contacts; Type: TABLE; Schema: control; Owner: -
--

CREATE TABLE control.scheduled_contacts (
    scheduled_contact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_refs character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    path_documents jsonb DEFAULT '{}'::jsonb NOT NULL,
    starts_at timestamp without time zone NOT NULL,
    ends_at timestamp without time zone,
    provider_contact_ref character varying(255),
    lifecycle_state character varying(255) NOT NULL,
    realized_contact_id character varying(255) COLLATE pg_catalog."C",
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    path_template_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    path_template_ref_documents jsonb DEFAULT '{}'::jsonb NOT NULL,
    link_assignment_ref_documents jsonb DEFAULT '{"items": []}'::jsonb NOT NULL,
    contact_intents character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    current_revision integer DEFAULT 1 NOT NULL,
    CONSTRAINT scheduled_contacts_current_revision_positive CHECK ((current_revision > 0))
);

--
-- Name: activation_executions activation_executions_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.activation_executions
    ADD CONSTRAINT activation_executions_pkey PRIMARY KEY (activation_execution_id);

--
-- Name: booking_resolutions booking_resolutions_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.booking_resolutions
    ADD CONSTRAINT booking_resolutions_pkey PRIMARY KEY (booking_resolution_id);

--
-- Name: command_approvals command_approvals_org_scope_idx_uniq; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_approvals
    ADD CONSTRAINT command_approvals_org_scope_idx_uniq UNIQUE (organization_id, mission_id, command_approval_id);

--
-- Name: command_approvals command_approvals_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_approvals
    ADD CONSTRAINT command_approvals_pkey PRIMARY KEY (command_approval_id);

--
-- Name: command_approvals command_approvals_scope_idx_uniq; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_approvals
    ADD CONSTRAINT command_approvals_scope_idx_uniq UNIQUE (mission_id, command_approval_id);

--
-- Name: command_group_events command_group_events_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_group_events
    ADD CONSTRAINT command_group_events_pkey PRIMARY KEY (event_id);

--
-- Name: command_groups command_groups_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_groups
    ADD CONSTRAINT command_groups_pkey PRIMARY KEY (command_group_id);

--
-- Name: command_queue_entries command_queue_entries_org_scope_idx_uniq; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_queue_entries
    ADD CONSTRAINT command_queue_entries_org_scope_idx_uniq UNIQUE (organization_id, mission_id, command_queue_entry_id);

--
-- Name: command_queue_entries command_queue_entries_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_queue_entries
    ADD CONSTRAINT command_queue_entries_pkey PRIMARY KEY (command_queue_entry_id);

--
-- Name: command_queue_entries command_queue_entries_request_org_scope_idx_uniq; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_queue_entries
    ADD CONSTRAINT command_queue_entries_request_org_scope_idx_uniq UNIQUE (organization_id, mission_id, command_request_id);

--
-- Name: command_queue_entries command_queue_entries_scope_idx_uniq; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_queue_entries
    ADD CONSTRAINT command_queue_entries_scope_idx_uniq UNIQUE (mission_id, command_queue_entry_id);

--
-- Name: command_release_attempts command_release_attempts_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_release_attempts
    ADD CONSTRAINT command_release_attempts_pkey PRIMARY KEY (command_release_attempt_id);

--
-- Name: command_requests command_requests_org_scope_idx_uniq; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_requests
    ADD CONSTRAINT command_requests_org_scope_idx_uniq UNIQUE (organization_id, mission_id, command_request_id);

--
-- Name: command_requests command_requests_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_requests
    ADD CONSTRAINT command_requests_pkey PRIMARY KEY (command_request_id);

--
-- Name: command_verifier_instances command_verifier_instances_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_verifier_instances
    ADD CONSTRAINT command_verifier_instances_pkey PRIMARY KEY (command_verifier_instance_id);

--
-- Name: contact_actions contact_actions_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.contact_actions
    ADD CONSTRAINT contact_actions_pkey PRIMARY KEY (contact_action_id);

--
-- Name: contact_pass_results contact_pass_results_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.contact_pass_results
    ADD CONSTRAINT contact_pass_results_pkey PRIMARY KEY (provider_reservation_id);

--
-- Name: contact_plan_execution_items contact_plan_execution_items_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.contact_plan_execution_items
    ADD CONSTRAINT contact_plan_execution_items_pkey PRIMARY KEY (contact_plan_execution_item_id);

--
-- Name: contact_plan_operations contact_plan_operations_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.contact_plan_operations
    ADD CONSTRAINT contact_plan_operations_pkey PRIMARY KEY (contact_plan_operation_id);

--
-- Name: contact_plan_submissions contact_plan_submissions_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.contact_plan_submissions
    ADD CONSTRAINT contact_plan_submissions_pkey PRIMARY KEY (contact_plan_submission_id);

--
-- Name: contact_schedule_operations contact_schedule_operations_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.contact_schedule_operations
    ADD CONSTRAINT contact_schedule_operations_pkey PRIMARY KEY (operation_id);

--
-- Name: fleet_automation_actions fleet_automation_actions_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_automation_actions
    ADD CONSTRAINT fleet_automation_actions_pkey PRIMARY KEY (fleet_automation_action_id);

--
-- Name: fleet_planning_decisions fleet_planning_decisions_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_decisions
    ADD CONSTRAINT fleet_planning_decisions_pkey PRIMARY KEY (fleet_planning_decision_id);

--
-- Name: fleet_planning_run_requirement_refs fleet_planning_run_requirement_refs_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_run_requirement_refs
    ADD CONSTRAINT fleet_planning_run_requirement_refs_pkey PRIMARY KEY (fleet_planning_run_requirement_ref_id);

--
-- Name: fleet_planning_runs fleet_planning_runs_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_runs
    ADD CONSTRAINT fleet_planning_runs_pkey PRIMARY KEY (fleet_planning_run_id);

--
-- Name: fleet_planning_score_documents fleet_planning_score_documents_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_score_documents
    ADD CONSTRAINT fleet_planning_score_documents_pkey PRIMARY KEY (mission_id, score_document_sha256);

--
-- Name: mission_active_binding_sets mission_active_binding_sets_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.mission_active_binding_sets
    ADD CONSTRAINT mission_active_binding_sets_pkey PRIMARY KEY (mission_id);

--
-- Name: mission_binding_set_activations mission_binding_set_activations_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.mission_binding_set_activations
    ADD CONSTRAINT mission_binding_set_activations_pkey PRIMARY KEY (activation_id);

--
-- Name: mission_generation_receipts mission_generation_receipts_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.mission_generation_receipts
    ADD CONSTRAINT mission_generation_receipts_pkey PRIMARY KEY (organization_id, mission_id, generation);

--
-- Name: orbit_element_sets orbit_element_sets_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.orbit_element_sets
    ADD CONSTRAINT orbit_element_sets_pkey PRIMARY KEY (element_set_id);

--
-- Name: pass_prediction_states pass_prediction_states_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.pass_prediction_states
    ADD CONSTRAINT pass_prediction_states_pkey PRIMARY KEY (mission_id);

--
-- Name: predicted_passes predicted_passes_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.predicted_passes
    ADD CONSTRAINT predicted_passes_pkey PRIMARY KEY (predicted_pass_id);

--
-- Name: provider_change_approvals provider_change_approvals_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_change_approvals
    ADD CONSTRAINT provider_change_approvals_pkey PRIMARY KEY (provider_change_approval_id);

--
-- Name: provider_ephemeris_states provider_ephemeris_states_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_ephemeris_states
    ADD CONSTRAINT provider_ephemeris_states_pkey PRIMARY KEY (mission_id, provider_id, spacecraft_id);

--
-- Name: provider_event_cursors provider_event_cursors_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_event_cursors
    ADD CONSTRAINT provider_event_cursors_pkey PRIMARY KEY (provider_event_cursor_id);

--
-- Name: provider_event_inbox provider_event_inbox_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_event_inbox
    ADD CONSTRAINT provider_event_inbox_pkey PRIMARY KEY (provider_event_inbox_id);

--
-- Name: provider_evidence provider_evidence_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_evidence
    ADD CONSTRAINT provider_evidence_pkey PRIMARY KEY (provider_evidence_id);

--
-- Name: provider_reservation_changes provider_reservation_changes_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_reservation_changes
    ADD CONSTRAINT provider_reservation_changes_pkey PRIMARY KEY (provider_reservation_change_id);

--
-- Name: provider_reservations provider_reservations_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_reservations
    ADD CONSTRAINT provider_reservations_pkey PRIMARY KEY (provider_reservation_id);

--
-- Name: realized_contacts realized_contacts_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.realized_contacts
    ADD CONSTRAINT realized_contacts_pkey PRIMARY KEY (realized_contact_id);

--
-- Name: scheduled_contact_revisions scheduled_contact_revisions_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.scheduled_contact_revisions
    ADD CONSTRAINT scheduled_contact_revisions_pkey PRIMARY KEY (scheduled_contact_revision_id);

--
-- Name: scheduled_contacts scheduled_contacts_pkey; Type: CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.scheduled_contacts
    ADD CONSTRAINT scheduled_contacts_pkey PRIMARY KEY (scheduled_contact_id);

--
-- Name: activation_executions_request_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX activation_executions_request_idx ON control.activation_executions USING btree (activation_request_id);

--
-- Name: booking_resolutions_conflicts_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX booking_resolutions_conflicts_idx ON control.booking_resolutions USING btree (organization_id, mission_id, starts_at) WHERE ((conflict_state)::text = ANY (ARRAY[('open'::character varying)::text, ('acknowledged'::character varying)::text]));

--
-- Name: booking_resolutions_contact_plan_execution_item_id_index; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX booking_resolutions_contact_plan_execution_item_id_index ON control.booking_resolutions USING btree (contact_plan_execution_item_id);

--
-- Name: booking_resolutions_organization_id_mission_id_provider_reserva; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX booking_resolutions_organization_id_mission_id_provider_reserva ON control.booking_resolutions USING btree (organization_id, mission_id, provider_reservation_id);

--
-- Name: command_approvals_organization_id_decided_at_DESC_command_appro; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX "command_approvals_organization_id_decided_at_DESC_command_appro" ON control.command_approvals USING btree (organization_id, decided_at DESC, command_approval_id DESC);

--
-- Name: command_approvals_organization_id_mission_id_command_request_id; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_approvals_organization_id_mission_id_command_request_id ON control.command_approvals USING btree (organization_id, mission_id, command_request_id, decided_at);

--
-- Name: command_drafts_owner_index; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX command_drafts_owner_index ON control.command_drafts USING btree (organization_id, mission_id, user_id);

--
-- Name: command_group_events_command_group_id_at_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_group_events_command_group_id_at_index ON control.command_group_events USING btree (command_group_id, at);

--
-- Name: command_groups_mission_id_state_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_groups_mission_id_state_index ON control.command_groups USING btree (mission_id, state);

--
-- Name: command_groups_operation_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX command_groups_operation_idx ON control.command_groups USING btree (mission_id, operation_id) WHERE (operation_id IS NOT NULL);

--
-- Name: command_queue_entries_active_release_attempt_id_index; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX command_queue_entries_active_release_attempt_id_index ON control.command_queue_entries USING btree (active_release_attempt_id) WHERE (active_release_attempt_id IS NOT NULL);

--
-- Name: command_queue_entries_lane_sequence_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_queue_entries_lane_sequence_idx ON control.command_queue_entries USING btree (organization_id, mission_id, queue_lane_key, queue_sequence);

--
-- Name: command_queue_entries_organization_id_mission_id_queue_lane_key; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_queue_entries_organization_id_mission_id_queue_lane_key ON control.command_queue_entries USING btree (organization_id, mission_id, queue_lane_key, lifecycle_state, priority, queue_sequence);

--
-- Name: command_queue_entries_organization_id_mission_id_source_endpoin; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_queue_entries_organization_id_mission_id_source_endpoin ON control.command_queue_entries USING btree (organization_id, mission_id, source_endpoint_ref);

--
-- Name: command_release_attempts_contact_org_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_release_attempts_contact_org_scope_idx ON control.command_release_attempts USING btree (organization_id, mission_id, realized_contact_id);

--
-- Name: command_release_attempts_queue_entry_org_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_release_attempts_queue_entry_org_scope_idx ON control.command_release_attempts USING btree (organization_id, mission_id, command_queue_entry_id);

--
-- Name: command_release_attempts_request_org_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_release_attempts_request_org_scope_idx ON control.command_release_attempts USING btree (organization_id, mission_id, command_request_id);

--
-- Name: command_release_attempts_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX command_release_attempts_scope_idx ON control.command_release_attempts USING btree (mission_id, command_release_attempt_id);

--
-- Name: command_requests_group_member_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX command_requests_group_member_idx ON control.command_requests USING btree (command_group_id, group_target_index, group_position);

--
-- Name: command_requests_organization_id_mission_id_requested_at_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_requests_organization_id_mission_id_requested_at_index ON control.command_requests USING btree (organization_id, mission_id, requested_at);

--
-- Name: command_requests_organization_id_mission_id_source_endpoint_ref; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_requests_organization_id_mission_id_source_endpoint_ref ON control.command_requests USING btree (organization_id, mission_id, source_endpoint_ref);

--
-- Name: command_verifier_instances_lane_state_org_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_verifier_instances_lane_state_org_scope_idx ON control.command_verifier_instances USING btree (organization_id, mission_id, source_endpoint_ref, lifecycle_state);

--
-- Name: command_verifier_instances_release_org_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_verifier_instances_release_org_scope_idx ON control.command_verifier_instances USING btree (organization_id, mission_id, command_release_attempt_id);

--
-- Name: command_verifier_instances_request_org_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_verifier_instances_request_org_scope_idx ON control.command_verifier_instances USING btree (organization_id, mission_id, command_request_id);

--
-- Name: command_verifier_instances_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX command_verifier_instances_scope_idx ON control.command_verifier_instances USING btree (mission_id, command_verifier_instance_id);

--
-- Name: command_verifier_instances_timeout_org_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX command_verifier_instances_timeout_org_scope_idx ON control.command_verifier_instances USING btree (organization_id, mission_id, lifecycle_state, timeout_at);

--
-- Name: contact_actions_mission_id_action_kind_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX contact_actions_mission_id_action_kind_index ON control.contact_actions USING btree (mission_id, action_kind);

--
-- Name: contact_actions_mission_id_occurred_at_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX contact_actions_mission_id_occurred_at_index ON control.contact_actions USING btree (mission_id, occurred_at);

--
-- Name: contact_actions_mission_id_realized_contact_id_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX contact_actions_mission_id_realized_contact_id_index ON control.contact_actions USING btree (mission_id, realized_contact_id);

--
-- Name: contact_actions_mission_id_scheduled_contact_id_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX contact_actions_mission_id_scheduled_contact_id_index ON control.contact_actions USING btree (mission_id, scheduled_contact_id);

--
-- Name: contact_actions_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX contact_actions_scope_idx ON control.contact_actions USING btree (mission_id, contact_action_id);

--
-- Name: contact_pass_results_organization_id_mission_id_contact_plan_id; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX contact_pass_results_organization_id_mission_id_contact_plan_id ON control.contact_pass_results USING btree (organization_id, mission_id, contact_plan_id);

--
-- Name: contact_pass_results_organization_id_mission_id_ground_station_; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX contact_pass_results_organization_id_mission_id_ground_station_ ON control.contact_pass_results USING btree (organization_id, mission_id, ground_station_ref, planned_aos);

--
-- Name: contact_pass_results_organization_id_mission_id_planned_aos_ind; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX contact_pass_results_organization_id_mission_id_planned_aos_ind ON control.contact_pass_results USING btree (organization_id, mission_id, planned_aos);

--
-- Name: contact_pass_results_organization_id_provider_id_closed_at_inde; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX contact_pass_results_organization_id_provider_id_closed_at_inde ON control.contact_pass_results USING btree (organization_id, provider_id, closed_at);

--
-- Name: contact_plan_execution_items_idempotency_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX contact_plan_execution_items_idempotency_idx ON control.contact_plan_execution_items USING btree (mission_id, idempotency_key);

--
-- Name: contact_plan_execution_items_selection_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX contact_plan_execution_items_selection_idx ON control.contact_plan_execution_items USING btree (contact_plan_id, contact_plan_version, contact_opportunity_snapshot_id);

--
-- Name: contact_plan_execution_items_state_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX contact_plan_execution_items_state_idx ON control.contact_plan_execution_items USING btree (organization_id, mission_id, lifecycle_state, updated_at);

--
-- Name: contact_plan_operations_scope_index; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX contact_plan_operations_scope_index ON control.contact_plan_operations USING btree (organization_id, mission_id, operation_id);

--
-- Name: contact_plan_submissions_round_index; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX contact_plan_submissions_round_index ON control.contact_plan_submissions USING btree (organization_id, mission_id, contact_plan_id, round);

--
-- Name: contact_schedule_operations_organization_id_user_id_mission_id_; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX contact_schedule_operations_organization_id_user_id_mission_id_ ON control.contact_schedule_operations USING btree (organization_id, user_id, mission_id, inserted_at);

--
-- Name: contact_schedule_unresolved_reservation; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX contact_schedule_unresolved_reservation ON control.contact_schedule_operations USING btree (organization_id, mission_id, reservation_id) WHERE ((status)::text = ANY (ARRAY[('accepted'::character varying)::text, ('unconfirmed'::character varying)::text]));

--
-- Name: fleet_automation_actions_idempotency_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX fleet_automation_actions_idempotency_idx ON control.fleet_automation_actions USING btree (idempotency_key);

--
-- Name: fleet_automation_actions_run_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX fleet_automation_actions_run_idx ON control.fleet_automation_actions USING btree (organization_id, mission_id, fleet_planning_run_id, action);

--
-- Name: fleet_planning_decisions_mission_id_score_document_sha256_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX fleet_planning_decisions_mission_id_score_document_sha256_index ON control.fleet_planning_decisions USING btree (mission_id, score_document_sha256);

--
-- Name: fleet_planning_decisions_review_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX fleet_planning_decisions_review_idx ON control.fleet_planning_decisions USING btree (organization_id, mission_id, disposition, score);

--
-- Name: fleet_planning_decisions_snapshot_uniq; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX fleet_planning_decisions_snapshot_uniq ON control.fleet_planning_decisions USING btree (fleet_planning_run_id, contact_opportunity_snapshot_id);

--
-- Name: fleet_planning_run_requirement_refs_input_uniq; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX fleet_planning_run_requirement_refs_input_uniq ON control.fleet_planning_run_requirement_refs USING btree (fleet_planning_run_id, contact_requirement_id, contact_requirement_version);

--
-- Name: fleet_planning_run_requirement_refs_progress_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX fleet_planning_run_requirement_refs_progress_idx ON control.fleet_planning_run_requirement_refs USING btree (organization_id, mission_id, input_state, result_state);

--
-- Name: fleet_planning_runs_mission_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX fleet_planning_runs_mission_idx ON control.fleet_planning_runs USING btree (organization_id, mission_id, inserted_at);

--
-- Name: fleet_planning_runs_mission_operation_id_index; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX fleet_planning_runs_mission_operation_id_index ON control.fleet_planning_runs USING btree (mission_id, operation_id) WHERE (operation_id IS NOT NULL);

--
-- Name: fleet_planning_runs_progress_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX fleet_planning_runs_progress_idx ON control.fleet_planning_runs USING btree (organization_id, mission_id, lifecycle_state, phase);

--
-- Name: mission_binding_set_activations_generation_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX mission_binding_set_activations_generation_idx ON control.mission_binding_set_activations USING btree (mission_id, generation);

--
-- Name: mission_binding_set_activations_request_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX mission_binding_set_activations_request_idx ON control.mission_binding_set_activations USING btree (activation_request_id) WHERE (activation_request_id IS NOT NULL);

--
-- Name: mission_binding_set_activations_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX mission_binding_set_activations_scope_idx ON control.mission_binding_set_activations USING btree (mission_id, activated_at);

--
-- Name: mission_generation_receipts_applied_at_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX mission_generation_receipts_applied_at_idx ON control.mission_generation_receipts USING btree (organization_id, mission_id, applied_at, generation);

--
-- Name: orbit_element_sets_history_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX orbit_element_sets_history_idx ON control.orbit_element_sets USING btree (mission_id, spacecraft_id, epoch DESC, element_set_id DESC);

--
-- Name: orbit_element_sets_natural_key; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX orbit_element_sets_natural_key ON control.orbit_element_sets USING btree (mission_id, spacecraft_id, epoch, content_sha256);

--
-- Name: predicted_passes_mission_aos_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX predicted_passes_mission_aos_idx ON control.predicted_passes USING btree (mission_id, aos, predicted_pass_id);

--
-- Name: predicted_passes_mission_long_los_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX predicted_passes_mission_long_los_idx ON control.predicted_passes USING btree (mission_id, los) WHERE ((los - aos) > '1 day'::interval);

--
-- Name: predicted_passes_spacecraft_aos_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX predicted_passes_spacecraft_aos_idx ON control.predicted_passes USING btree (mission_id, spacecraft_id, aos, predicted_pass_id);

--
-- Name: predicted_passes_station_aos_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX predicted_passes_station_aos_idx ON control.predicted_passes USING btree (mission_id, ground_station_id, aos, predicted_pass_id);

--
-- Name: provider_change_approvals_change_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX provider_change_approvals_change_idx ON control.provider_change_approvals USING btree (provider_reservation_change_id);

--
-- Name: provider_ephemeris_states_due_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_ephemeris_states_due_idx ON control.provider_ephemeris_states USING btree (next_retry_at) WHERE (next_retry_at IS NOT NULL);

--
-- Name: provider_event_cursors_claim_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_event_cursors_claim_idx ON control.provider_event_cursors USING btree (health, lease_expires_at);

--
-- Name: provider_event_cursors_stream_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX provider_event_cursors_stream_idx ON control.provider_event_cursors USING btree (organization_id, provider_account_id, provider_account_version, environment_ref, channel_ref, stream_ref);

--
-- Name: provider_event_inbox_content_identity_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX provider_event_inbox_content_identity_idx ON control.provider_event_inbox USING btree (organization_id, provider_account_id, provider_account_version, environment_ref, channel_ref, provider_event_id, content_sha256);

--
-- Name: provider_event_inbox_identity_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_event_inbox_identity_idx ON control.provider_event_inbox USING btree (organization_id, provider_account_id, provider_account_version, environment_ref, channel_ref, provider_event_id);

--
-- Name: provider_event_inbox_processing_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_event_inbox_processing_idx ON control.provider_event_inbox USING btree (processing_state, received_at);

--
-- Name: provider_evidence_account_time_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_evidence_account_time_idx ON control.provider_evidence USING btree (organization_id, provider_account_id, captured_at);

--
-- Name: provider_evidence_content_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX provider_evidence_content_idx ON control.provider_evidence USING btree (organization_id, provider_account_id, schema_type, media_type, content_sha256);

--
-- Name: provider_reservation_changes_identity_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX provider_reservation_changes_identity_idx ON control.provider_reservation_changes USING btree (provider_reservation_id, change_identity);

--
-- Name: provider_reservation_changes_queue_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_reservation_changes_queue_idx ON control.provider_reservation_changes USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: provider_reservation_changes_revision_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_reservation_changes_revision_idx ON control.provider_reservation_changes USING btree (provider_reservation_id, provider_revision);

--
-- Name: provider_reservations_contact_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_reservations_contact_idx ON control.provider_reservations USING btree (organization_id, mission_id, scheduled_contact_id);

--
-- Name: provider_reservations_contact_plan_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_reservations_contact_plan_idx ON control.provider_reservations USING btree (organization_id, mission_id, contact_plan_id, contact_plan_version) WHERE (contact_plan_id IS NOT NULL);

--
-- Name: provider_reservations_idempotency_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX provider_reservations_idempotency_idx ON control.provider_reservations USING btree (mission_id, provider_profile_id, idempotency_key);

--
-- Name: provider_reservations_provider_idempotency_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX provider_reservations_provider_idempotency_idx ON control.provider_reservations USING btree (mission_id, provider_id, idempotency_key) WHERE (provider_id IS NOT NULL);

--
-- Name: provider_reservations_provider_ref_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX provider_reservations_provider_ref_idx ON control.provider_reservations USING btree (mission_id, provider_contact_ref) WHERE (provider_contact_ref IS NOT NULL);

--
-- Name: provider_reservations_reconciliation_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_reservations_reconciliation_idx ON control.provider_reservations USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: provider_reservations_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX provider_reservations_scope_idx ON control.provider_reservations USING btree (mission_id, provider_reservation_id);

--
-- Name: provider_reservations_transport_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_reservations_transport_idx ON control.provider_reservations USING btree (mission_id, transport_id, transport_version);

--
-- Name: provider_reservations_window_cursor_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_reservations_window_cursor_idx ON control.provider_reservations USING btree (organization_id, mission_id, starts_at, provider_reservation_id);

--
-- Name: provider_reservations_window_end_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX provider_reservations_window_end_idx ON control.provider_reservations USING btree (organization_id, mission_id, ends_at);

--
-- Name: realized_contacts_mission_id_lifecycle_state_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX realized_contacts_mission_id_lifecycle_state_index ON control.realized_contacts USING btree (mission_id, lifecycle_state);

--
-- Name: realized_contacts_mission_id_scheduled_contact_id_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX realized_contacts_mission_id_scheduled_contact_id_index ON control.realized_contacts USING btree (mission_id, scheduled_contact_id);

--
-- Name: realized_contacts_scheduler_active_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX realized_contacts_scheduler_active_idx ON control.realized_contacts USING btree (realized_at, realized_contact_id) WHERE ((lifecycle_state)::text = 'active'::text);

--
-- Name: realized_contacts_scheduler_active_schedule_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX realized_contacts_scheduler_active_schedule_idx ON control.realized_contacts USING btree (mission_id, scheduled_contact_id, realized_contact_id) WHERE (((lifecycle_state)::text = 'active'::text) AND (scheduled_contact_id IS NOT NULL));

--
-- Name: realized_contacts_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX realized_contacts_scope_idx ON control.realized_contacts USING btree (mission_id, realized_contact_id);

--
-- Name: scheduled_contact_revisions_change_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX scheduled_contact_revisions_change_idx ON control.scheduled_contact_revisions USING btree (provider_reservation_change_id) WHERE (provider_reservation_change_id IS NOT NULL);

--
-- Name: scheduled_contact_revisions_revision_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX scheduled_contact_revisions_revision_idx ON control.scheduled_contact_revisions USING btree (scheduled_contact_id, revision);

--
-- Name: scheduled_contacts_mission_id_lifecycle_state_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX scheduled_contacts_mission_id_lifecycle_state_index ON control.scheduled_contacts USING btree (mission_id, lifecycle_state);

--
-- Name: scheduled_contacts_mission_id_starts_at_index; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX scheduled_contacts_mission_id_starts_at_index ON control.scheduled_contacts USING btree (mission_id, starts_at);

--
-- Name: scheduled_contacts_scheduler_completed_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX scheduled_contacts_scheduler_completed_idx ON control.scheduled_contacts USING btree (ends_at, scheduled_contact_id) WHERE (((lifecycle_state)::text = 'realized'::text) AND (ends_at IS NOT NULL));

--
-- Name: scheduled_contacts_scheduler_due_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX scheduled_contacts_scheduler_due_idx ON control.scheduled_contacts USING btree (starts_at, scheduled_contact_id) WHERE ((lifecycle_state)::text = 'scheduled'::text);

--
-- Name: scheduled_contacts_scheduler_expired_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE INDEX scheduled_contacts_scheduler_expired_idx ON control.scheduled_contacts USING btree (ends_at, scheduled_contact_id) WHERE (((lifecycle_state)::text = 'scheduled'::text) AND (ends_at IS NOT NULL));

--
-- Name: scheduled_contacts_scope_idx; Type: INDEX; Schema: control; Owner: -
--

CREATE UNIQUE INDEX scheduled_contacts_scope_idx ON control.scheduled_contacts USING btree (mission_id, scheduled_contact_id);

--
-- Name: command_approvals command_approvals_append_only_rows; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER command_approvals_append_only_rows BEFORE DELETE OR UPDATE ON control.command_approvals FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: command_approvals command_approvals_append_only_truncate; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER command_approvals_append_only_truncate BEFORE TRUNCATE ON control.command_approvals FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: contact_plan_submissions contact_plan_submissions_append_only_rows; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER contact_plan_submissions_append_only_rows BEFORE DELETE OR UPDATE ON control.contact_plan_submissions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: contact_plan_submissions contact_plan_submissions_append_only_truncate; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER contact_plan_submissions_append_only_truncate BEFORE TRUNCATE ON control.contact_plan_submissions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_generation_receipts mission_generation_receipts_append_only_rows; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER mission_generation_receipts_append_only_rows BEFORE DELETE OR UPDATE ON control.mission_generation_receipts FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_generation_receipts mission_generation_receipts_append_only_truncate; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER mission_generation_receipts_append_only_truncate BEFORE TRUNCATE ON control.mission_generation_receipts FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: provider_change_approvals provider_change_approvals_append_only_rows; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER provider_change_approvals_append_only_rows BEFORE DELETE OR UPDATE ON control.provider_change_approvals FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: provider_change_approvals provider_change_approvals_append_only_truncate; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER provider_change_approvals_append_only_truncate BEFORE TRUNCATE ON control.provider_change_approvals FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: command_approvals sync_organization_id_from_mission; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON control.command_approvals FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: command_group_events sync_organization_id_from_mission; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON control.command_group_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: command_groups sync_organization_id_from_mission; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON control.command_groups FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: command_queue_entries sync_organization_id_from_mission; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON control.command_queue_entries FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: command_requests sync_organization_id_from_mission; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON control.command_requests FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: contact_actions sync_organization_id_from_mission; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON control.contact_actions FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_active_binding_sets sync_organization_id_from_mission; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON control.mission_active_binding_sets FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_binding_set_activations sync_organization_id_from_mission; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON control.mission_binding_set_activations FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: orbit_element_sets sync_organization_id_from_mission; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON control.orbit_element_sets FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: realized_contacts sync_organization_id_from_mission; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON control.realized_contacts FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: scheduled_contacts sync_organization_id_from_mission; Type: TRIGGER; Schema: control; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON control.scheduled_contacts FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: activation_executions activation_executions_activation_request_id_fkey; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.activation_executions
    ADD CONSTRAINT activation_executions_activation_request_id_fkey FOREIGN KEY (activation_request_id) REFERENCES management.activation_requests(activation_request_id) ON DELETE RESTRICT;

--
-- Name: command_approvals command_approvals_org_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_approvals
    ADD CONSTRAINT command_approvals_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: command_approvals command_approvals_request_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_approvals
    ADD CONSTRAINT command_approvals_request_fk FOREIGN KEY (organization_id, mission_id, command_request_id) REFERENCES control.command_requests(organization_id, mission_id, command_request_id);

--
-- Name: command_group_events command_group_events_command_group_id_fkey; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_group_events
    ADD CONSTRAINT command_group_events_command_group_id_fkey FOREIGN KEY (command_group_id) REFERENCES control.command_groups(command_group_id) ON DELETE CASCADE;

--
-- Name: command_queue_entries command_queue_entries_org_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_queue_entries
    ADD CONSTRAINT command_queue_entries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: command_queue_entries command_queue_entries_request_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_queue_entries
    ADD CONSTRAINT command_queue_entries_request_fk FOREIGN KEY (organization_id, mission_id, command_request_id) REFERENCES control.command_requests(organization_id, mission_id, command_request_id);

--
-- Name: command_requests command_requests_command_group_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_requests
    ADD CONSTRAINT command_requests_command_group_fk FOREIGN KEY (command_group_id) REFERENCES control.command_groups(command_group_id);

--
-- Name: command_requests command_requests_org_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.command_requests
    ADD CONSTRAINT command_requests_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: contact_actions contact_actions_org_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.contact_actions
    ADD CONSTRAINT contact_actions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: contact_plan_execution_items contact_plan_execution_items_plan_version_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.contact_plan_execution_items
    ADD CONSTRAINT contact_plan_execution_items_plan_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES management.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_plan_execution_items contact_plan_execution_items_reservation_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.contact_plan_execution_items
    ADD CONSTRAINT contact_plan_execution_items_reservation_fk FOREIGN KEY (provider_reservation_id) REFERENCES control.provider_reservations(provider_reservation_id);

--
-- Name: contact_plan_execution_items contact_plan_execution_items_snapshot_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.contact_plan_execution_items
    ADD CONSTRAINT contact_plan_execution_items_snapshot_fk FOREIGN KEY (contact_opportunity_snapshot_id) REFERENCES management.contact_opportunity_snapshots(contact_opportunity_snapshot_id);

--
-- Name: fleet_automation_actions fleet_automation_actions_grant_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_automation_actions
    ADD CONSTRAINT fleet_automation_actions_grant_fk FOREIGN KEY (automation_grant_id) REFERENCES management.automation_grants(automation_grant_id);

--
-- Name: fleet_automation_actions fleet_automation_actions_plan_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_automation_actions
    ADD CONSTRAINT fleet_automation_actions_plan_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES management.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: fleet_automation_actions fleet_automation_actions_run_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_automation_actions
    ADD CONSTRAINT fleet_automation_actions_run_fk FOREIGN KEY (fleet_planning_run_id) REFERENCES control.fleet_planning_runs(fleet_planning_run_id);

--
-- Name: fleet_planning_decisions fleet_planning_decisions_run_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_decisions
    ADD CONSTRAINT fleet_planning_decisions_run_fk FOREIGN KEY (fleet_planning_run_id) REFERENCES control.fleet_planning_runs(fleet_planning_run_id);

--
-- Name: fleet_planning_decisions fleet_planning_decisions_score_document_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_decisions
    ADD CONSTRAINT fleet_planning_decisions_score_document_fk FOREIGN KEY (mission_id, score_document_sha256) REFERENCES control.fleet_planning_score_documents(mission_id, score_document_sha256) ON DELETE RESTRICT;

--
-- Name: fleet_planning_decisions fleet_planning_decisions_snapshot_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_decisions
    ADD CONSTRAINT fleet_planning_decisions_snapshot_fk FOREIGN KEY (contact_opportunity_snapshot_id) REFERENCES management.contact_opportunity_snapshots(contact_opportunity_snapshot_id);

--
-- Name: fleet_planning_run_requirement_refs fleet_planning_run_requirement_refs_planning_run_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_run_requirement_refs
    ADD CONSTRAINT fleet_planning_run_requirement_refs_planning_run_fk FOREIGN KEY (contact_planning_run_id) REFERENCES management.contact_planning_runs(contact_planning_run_id);

--
-- Name: fleet_planning_run_requirement_refs fleet_planning_run_requirement_refs_requirement_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_run_requirement_refs
    ADD CONSTRAINT fleet_planning_run_requirement_refs_requirement_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, contact_requirement_version) REFERENCES management.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

--
-- Name: fleet_planning_run_requirement_refs fleet_planning_run_requirement_refs_run_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_run_requirement_refs
    ADD CONSTRAINT fleet_planning_run_requirement_refs_run_fk FOREIGN KEY (fleet_planning_run_id) REFERENCES control.fleet_planning_runs(fleet_planning_run_id);

--
-- Name: fleet_planning_runs fleet_planning_runs_candidate_plan_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_runs
    ADD CONSTRAINT fleet_planning_runs_candidate_plan_fk FOREIGN KEY (organization_id, mission_id, candidate_contact_plan_id, candidate_contact_plan_version) REFERENCES management.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: fleet_planning_runs fleet_planning_runs_policy_version_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_runs
    ADD CONSTRAINT fleet_planning_runs_policy_version_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id, fleet_planning_policy_version) REFERENCES management.fleet_planning_policy_versions(organization_id, mission_id, fleet_planning_policy_id, version);

--
-- Name: fleet_planning_runs fleet_planning_runs_source_plan_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_runs
    ADD CONSTRAINT fleet_planning_runs_source_plan_fk FOREIGN KEY (organization_id, mission_id, source_contact_plan_id, source_contact_plan_version) REFERENCES management.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: fleet_planning_runs fleet_planning_runs_source_run_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_runs
    ADD CONSTRAINT fleet_planning_runs_source_run_fk FOREIGN KEY (source_fleet_planning_run_id) REFERENCES control.fleet_planning_runs(fleet_planning_run_id);

--
-- Name: fleet_planning_score_documents fleet_planning_score_documents_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.fleet_planning_score_documents
    ADD CONSTRAINT fleet_planning_score_documents_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_active_binding_sets mission_active_binding_sets_activation_id_fkey; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.mission_active_binding_sets
    ADD CONSTRAINT mission_active_binding_sets_activation_id_fkey FOREIGN KEY (activation_id) REFERENCES control.mission_binding_set_activations(activation_id) ON DELETE CASCADE;

--
-- Name: mission_active_binding_sets mission_active_binding_sets_activation_request_id_fkey; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.mission_active_binding_sets
    ADD CONSTRAINT mission_active_binding_sets_activation_request_id_fkey FOREIGN KEY (activation_request_id) REFERENCES management.activation_requests(activation_request_id) ON DELETE RESTRICT;

--
-- Name: mission_active_binding_sets mission_active_binding_sets_org_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.mission_active_binding_sets
    ADD CONSTRAINT mission_active_binding_sets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_binding_set_activations mission_binding_set_activations_activation_request_id_fkey; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.mission_binding_set_activations
    ADD CONSTRAINT mission_binding_set_activations_activation_request_id_fkey FOREIGN KEY (activation_request_id) REFERENCES management.activation_requests(activation_request_id) ON DELETE RESTRICT;

--
-- Name: mission_binding_set_activations mission_binding_set_activations_org_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.mission_binding_set_activations
    ADD CONSTRAINT mission_binding_set_activations_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_generation_receipts mission_generation_receipts_activation_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.mission_generation_receipts
    ADD CONSTRAINT mission_generation_receipts_activation_fk FOREIGN KEY (activation_id) REFERENCES control.mission_binding_set_activations(activation_id);

--
-- Name: mission_generation_receipts mission_generation_receipts_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.mission_generation_receipts
    ADD CONSTRAINT mission_generation_receipts_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: orbit_element_sets orbit_element_sets_org_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.orbit_element_sets
    ADD CONSTRAINT orbit_element_sets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: orbit_element_sets orbit_element_sets_spacecraft_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.orbit_element_sets
    ADD CONSTRAINT orbit_element_sets_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES management.mission_spacecraft(organization_id, mission_id, spacecraft_id) ON DELETE CASCADE;

--
-- Name: pass_prediction_states pass_prediction_states_org_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.pass_prediction_states
    ADD CONSTRAINT pass_prediction_states_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id) ON DELETE CASCADE;

--
-- Name: predicted_passes predicted_passes_spacecraft_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.predicted_passes
    ADD CONSTRAINT predicted_passes_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES management.mission_spacecraft(organization_id, mission_id, spacecraft_id) ON DELETE CASCADE;

--
-- Name: provider_change_approvals provider_change_approvals_change_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_change_approvals
    ADD CONSTRAINT provider_change_approvals_change_fk FOREIGN KEY (provider_reservation_change_id) REFERENCES control.provider_reservation_changes(provider_reservation_change_id);

--
-- Name: provider_ephemeris_states provider_ephemeris_states_spacecraft_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_ephemeris_states
    ADD CONSTRAINT provider_ephemeris_states_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES management.mission_spacecraft(organization_id, mission_id, spacecraft_id) ON DELETE CASCADE;

--
-- Name: provider_event_cursors provider_event_cursors_account_version_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_event_cursors
    ADD CONSTRAINT provider_event_cursors_account_version_fk FOREIGN KEY (organization_id, provider_account_id, provider_account_version) REFERENCES management.provider_account_versions(organization_id, provider_account_id, version);

--
-- Name: provider_event_inbox provider_event_inbox_account_version_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_event_inbox
    ADD CONSTRAINT provider_event_inbox_account_version_fk FOREIGN KEY (organization_id, provider_account_id, provider_account_version) REFERENCES management.provider_account_versions(organization_id, provider_account_id, version);

--
-- Name: provider_event_inbox provider_event_inbox_cursor_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_event_inbox
    ADD CONSTRAINT provider_event_inbox_cursor_fk FOREIGN KEY (provider_event_cursor_id) REFERENCES control.provider_event_cursors(provider_event_cursor_id);

--
-- Name: provider_event_inbox provider_event_inbox_evidence_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_event_inbox
    ADD CONSTRAINT provider_event_inbox_evidence_fk FOREIGN KEY (provider_evidence_id) REFERENCES control.provider_evidence(provider_evidence_id);

--
-- Name: provider_reservation_changes provider_reservation_changes_reservation_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_reservation_changes
    ADD CONSTRAINT provider_reservation_changes_reservation_fk FOREIGN KEY (provider_reservation_id) REFERENCES control.provider_reservations(provider_reservation_id);

--
-- Name: provider_reservations provider_reservations_account_version_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_reservations
    ADD CONSTRAINT provider_reservations_account_version_fk FOREIGN KEY (organization_id, provider_account_id, provider_account_version) REFERENCES management.provider_account_versions(organization_id, provider_account_id, version);

--
-- Name: provider_reservations provider_reservations_contact_plan_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_reservations
    ADD CONSTRAINT provider_reservations_contact_plan_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES management.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: provider_reservations provider_reservations_contact_requirement_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_reservations
    ADD CONSTRAINT provider_reservations_contact_requirement_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, contact_requirement_version) REFERENCES management.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

--
-- Name: provider_reservations provider_reservations_grant_version_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_reservations
    ADD CONSTRAINT provider_reservations_grant_version_fk FOREIGN KEY (organization_id, mission_id, provider_account_grant_id, provider_account_grant_version) REFERENCES management.provider_account_grants(organization_id, mission_id, provider_account_grant_id, version);

--
-- Name: provider_reservations provider_reservations_mission_provider_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_reservations
    ADD CONSTRAINT provider_reservations_mission_provider_fk FOREIGN KEY (mission_id, provider_id, provider_version) REFERENCES management.mission_providers(mission_id, provider_id, version);

--
-- Name: provider_reservations provider_reservations_opportunity_snapshot_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_reservations
    ADD CONSTRAINT provider_reservations_opportunity_snapshot_fk FOREIGN KEY (contact_opportunity_snapshot_id) REFERENCES management.contact_opportunity_snapshots(contact_opportunity_snapshot_id);

--
-- Name: provider_reservations provider_reservations_transport_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.provider_reservations
    ADD CONSTRAINT provider_reservations_transport_fk FOREIGN KEY (mission_id, transport_id, transport_version) REFERENCES management.comms_transports(mission_id, transport_id, version);

--
-- Name: realized_contacts realized_contacts_org_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.realized_contacts
    ADD CONSTRAINT realized_contacts_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: scheduled_contact_revisions scheduled_contact_revisions_change_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.scheduled_contact_revisions
    ADD CONSTRAINT scheduled_contact_revisions_change_fk FOREIGN KEY (provider_reservation_change_id) REFERENCES control.provider_reservation_changes(provider_reservation_change_id);

--
-- Name: scheduled_contact_revisions scheduled_contact_revisions_contact_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.scheduled_contact_revisions
    ADD CONSTRAINT scheduled_contact_revisions_contact_fk FOREIGN KEY (scheduled_contact_id) REFERENCES control.scheduled_contacts(scheduled_contact_id);

--
-- Name: scheduled_contacts scheduled_contacts_org_mission_fk; Type: FK CONSTRAINT; Schema: control; Owner: -
--

ALTER TABLE ONLY control.scheduled_contacts
    ADD CONSTRAINT scheduled_contacts_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- PostgreSQL database dump complete
--


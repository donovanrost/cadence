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
-- Name: contacts; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA contacts;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: booking_resolutions; Type: TABLE; Schema: contacts; Owner: -
--

CREATE TABLE contacts.booking_resolutions (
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
-- Name: contact_actions; Type: TABLE; Schema: contacts; Owner: -
--

CREATE TABLE contacts.contact_actions (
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
-- Name: contact_pass_results; Type: TABLE; Schema: contacts; Owner: -
--

CREATE TABLE contacts.contact_pass_results (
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
-- Name: contact_schedule_operations; Type: TABLE; Schema: contacts; Owner: -
--

CREATE TABLE contacts.contact_schedule_operations (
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
-- Name: provider_change_approvals; Type: TABLE; Schema: contacts; Owner: -
--

CREATE TABLE contacts.provider_change_approvals (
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
-- Name: provider_reservation_changes; Type: TABLE; Schema: contacts; Owner: -
--

CREATE TABLE contacts.provider_reservation_changes (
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
-- Name: provider_reservations; Type: TABLE; Schema: contacts; Owner: -
--

CREATE TABLE contacts.provider_reservations (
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
-- Name: realized_contacts; Type: TABLE; Schema: contacts; Owner: -
--

CREATE TABLE contacts.realized_contacts (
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
-- Name: scheduled_contact_revisions; Type: TABLE; Schema: contacts; Owner: -
--

CREATE TABLE contacts.scheduled_contact_revisions (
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
-- Name: scheduled_contacts; Type: TABLE; Schema: contacts; Owner: -
--

CREATE TABLE contacts.scheduled_contacts (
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
-- Name: booking_resolutions booking_resolutions_pkey; Type: CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.booking_resolutions
    ADD CONSTRAINT booking_resolutions_pkey PRIMARY KEY (booking_resolution_id);

--
-- Name: contact_actions contact_actions_pkey; Type: CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.contact_actions
    ADD CONSTRAINT contact_actions_pkey PRIMARY KEY (contact_action_id);

--
-- Name: contact_pass_results contact_pass_results_pkey; Type: CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.contact_pass_results
    ADD CONSTRAINT contact_pass_results_pkey PRIMARY KEY (provider_reservation_id);

--
-- Name: contact_schedule_operations contact_schedule_operations_pkey; Type: CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.contact_schedule_operations
    ADD CONSTRAINT contact_schedule_operations_pkey PRIMARY KEY (operation_id);

--
-- Name: provider_change_approvals provider_change_approvals_pkey; Type: CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.provider_change_approvals
    ADD CONSTRAINT provider_change_approvals_pkey PRIMARY KEY (provider_change_approval_id);

--
-- Name: provider_reservation_changes provider_reservation_changes_pkey; Type: CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.provider_reservation_changes
    ADD CONSTRAINT provider_reservation_changes_pkey PRIMARY KEY (provider_reservation_change_id);

--
-- Name: provider_reservations provider_reservations_pkey; Type: CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.provider_reservations
    ADD CONSTRAINT provider_reservations_pkey PRIMARY KEY (provider_reservation_id);

--
-- Name: realized_contacts realized_contacts_pkey; Type: CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.realized_contacts
    ADD CONSTRAINT realized_contacts_pkey PRIMARY KEY (realized_contact_id);

--
-- Name: scheduled_contact_revisions scheduled_contact_revisions_pkey; Type: CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.scheduled_contact_revisions
    ADD CONSTRAINT scheduled_contact_revisions_pkey PRIMARY KEY (scheduled_contact_revision_id);

--
-- Name: scheduled_contacts scheduled_contacts_pkey; Type: CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.scheduled_contacts
    ADD CONSTRAINT scheduled_contacts_pkey PRIMARY KEY (scheduled_contact_id);

--
-- Name: booking_resolutions_conflicts_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX booking_resolutions_conflicts_idx ON contacts.booking_resolutions USING btree (organization_id, mission_id, starts_at) WHERE ((conflict_state)::text = ANY (ARRAY[('open'::character varying)::text, ('acknowledged'::character varying)::text]));

--
-- Name: booking_resolutions_contact_plan_execution_item_id_index; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX booking_resolutions_contact_plan_execution_item_id_index ON contacts.booking_resolutions USING btree (contact_plan_execution_item_id);

--
-- Name: booking_resolutions_organization_id_mission_id_provider_reserva; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX booking_resolutions_organization_id_mission_id_provider_reserva ON contacts.booking_resolutions USING btree (organization_id, mission_id, provider_reservation_id);

--
-- Name: contact_actions_mission_id_action_kind_index; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX contact_actions_mission_id_action_kind_index ON contacts.contact_actions USING btree (mission_id, action_kind);

--
-- Name: contact_actions_mission_id_occurred_at_index; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX contact_actions_mission_id_occurred_at_index ON contacts.contact_actions USING btree (mission_id, occurred_at);

--
-- Name: contact_actions_mission_id_realized_contact_id_index; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX contact_actions_mission_id_realized_contact_id_index ON contacts.contact_actions USING btree (mission_id, realized_contact_id);

--
-- Name: contact_actions_mission_id_scheduled_contact_id_index; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX contact_actions_mission_id_scheduled_contact_id_index ON contacts.contact_actions USING btree (mission_id, scheduled_contact_id);

--
-- Name: contact_actions_scope_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX contact_actions_scope_idx ON contacts.contact_actions USING btree (mission_id, contact_action_id);

--
-- Name: contact_pass_results_organization_id_mission_id_contact_plan_id; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX contact_pass_results_organization_id_mission_id_contact_plan_id ON contacts.contact_pass_results USING btree (organization_id, mission_id, contact_plan_id);

--
-- Name: contact_pass_results_organization_id_mission_id_ground_station_; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX contact_pass_results_organization_id_mission_id_ground_station_ ON contacts.contact_pass_results USING btree (organization_id, mission_id, ground_station_ref, planned_aos);

--
-- Name: contact_pass_results_organization_id_mission_id_planned_aos_ind; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX contact_pass_results_organization_id_mission_id_planned_aos_ind ON contacts.contact_pass_results USING btree (organization_id, mission_id, planned_aos);

--
-- Name: contact_pass_results_organization_id_provider_id_closed_at_inde; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX contact_pass_results_organization_id_provider_id_closed_at_inde ON contacts.contact_pass_results USING btree (organization_id, provider_id, closed_at);

--
-- Name: contact_schedule_operations_organization_id_user_id_mission_id_; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX contact_schedule_operations_organization_id_user_id_mission_id_ ON contacts.contact_schedule_operations USING btree (organization_id, user_id, mission_id, inserted_at);

--
-- Name: contact_schedule_unresolved_reservation; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX contact_schedule_unresolved_reservation ON contacts.contact_schedule_operations USING btree (organization_id, mission_id, reservation_id) WHERE ((status)::text = ANY (ARRAY[('accepted'::character varying)::text, ('unconfirmed'::character varying)::text]));

--
-- Name: provider_change_approvals_change_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX provider_change_approvals_change_idx ON contacts.provider_change_approvals USING btree (provider_reservation_change_id);

--
-- Name: provider_reservation_changes_identity_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX provider_reservation_changes_identity_idx ON contacts.provider_reservation_changes USING btree (provider_reservation_id, change_identity);

--
-- Name: provider_reservation_changes_queue_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX provider_reservation_changes_queue_idx ON contacts.provider_reservation_changes USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: provider_reservation_changes_revision_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX provider_reservation_changes_revision_idx ON contacts.provider_reservation_changes USING btree (provider_reservation_id, provider_revision);

--
-- Name: provider_reservations_contact_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX provider_reservations_contact_idx ON contacts.provider_reservations USING btree (organization_id, mission_id, scheduled_contact_id);

--
-- Name: provider_reservations_contact_plan_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX provider_reservations_contact_plan_idx ON contacts.provider_reservations USING btree (organization_id, mission_id, contact_plan_id, contact_plan_version) WHERE (contact_plan_id IS NOT NULL);

--
-- Name: provider_reservations_idempotency_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX provider_reservations_idempotency_idx ON contacts.provider_reservations USING btree (mission_id, provider_profile_id, idempotency_key);

--
-- Name: provider_reservations_provider_idempotency_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX provider_reservations_provider_idempotency_idx ON contacts.provider_reservations USING btree (mission_id, provider_id, idempotency_key) WHERE (provider_id IS NOT NULL);

--
-- Name: provider_reservations_provider_ref_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX provider_reservations_provider_ref_idx ON contacts.provider_reservations USING btree (mission_id, provider_contact_ref) WHERE (provider_contact_ref IS NOT NULL);

--
-- Name: provider_reservations_reconciliation_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX provider_reservations_reconciliation_idx ON contacts.provider_reservations USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: provider_reservations_scope_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX provider_reservations_scope_idx ON contacts.provider_reservations USING btree (mission_id, provider_reservation_id);

--
-- Name: provider_reservations_transport_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX provider_reservations_transport_idx ON contacts.provider_reservations USING btree (mission_id, transport_id, transport_version);

--
-- Name: provider_reservations_window_cursor_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX provider_reservations_window_cursor_idx ON contacts.provider_reservations USING btree (organization_id, mission_id, starts_at, provider_reservation_id);

--
-- Name: provider_reservations_window_end_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX provider_reservations_window_end_idx ON contacts.provider_reservations USING btree (organization_id, mission_id, ends_at);

--
-- Name: realized_contacts_mission_id_lifecycle_state_index; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX realized_contacts_mission_id_lifecycle_state_index ON contacts.realized_contacts USING btree (mission_id, lifecycle_state);

--
-- Name: realized_contacts_mission_id_scheduled_contact_id_index; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX realized_contacts_mission_id_scheduled_contact_id_index ON contacts.realized_contacts USING btree (mission_id, scheduled_contact_id);

--
-- Name: realized_contacts_scheduler_active_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX realized_contacts_scheduler_active_idx ON contacts.realized_contacts USING btree (realized_at, realized_contact_id) WHERE ((lifecycle_state)::text = 'active'::text);

--
-- Name: realized_contacts_scheduler_active_schedule_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX realized_contacts_scheduler_active_schedule_idx ON contacts.realized_contacts USING btree (mission_id, scheduled_contact_id, realized_contact_id) WHERE (((lifecycle_state)::text = 'active'::text) AND (scheduled_contact_id IS NOT NULL));

--
-- Name: realized_contacts_scope_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX realized_contacts_scope_idx ON contacts.realized_contacts USING btree (mission_id, realized_contact_id);

--
-- Name: scheduled_contact_revisions_change_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX scheduled_contact_revisions_change_idx ON contacts.scheduled_contact_revisions USING btree (provider_reservation_change_id) WHERE (provider_reservation_change_id IS NOT NULL);

--
-- Name: scheduled_contact_revisions_revision_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX scheduled_contact_revisions_revision_idx ON contacts.scheduled_contact_revisions USING btree (scheduled_contact_id, revision);

--
-- Name: scheduled_contacts_mission_id_lifecycle_state_index; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX scheduled_contacts_mission_id_lifecycle_state_index ON contacts.scheduled_contacts USING btree (mission_id, lifecycle_state);

--
-- Name: scheduled_contacts_mission_id_starts_at_index; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX scheduled_contacts_mission_id_starts_at_index ON contacts.scheduled_contacts USING btree (mission_id, starts_at);

--
-- Name: scheduled_contacts_scheduler_completed_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX scheduled_contacts_scheduler_completed_idx ON contacts.scheduled_contacts USING btree (ends_at, scheduled_contact_id) WHERE (((lifecycle_state)::text = 'realized'::text) AND (ends_at IS NOT NULL));

--
-- Name: scheduled_contacts_scheduler_due_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX scheduled_contacts_scheduler_due_idx ON contacts.scheduled_contacts USING btree (starts_at, scheduled_contact_id) WHERE ((lifecycle_state)::text = 'scheduled'::text);

--
-- Name: scheduled_contacts_scheduler_expired_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE INDEX scheduled_contacts_scheduler_expired_idx ON contacts.scheduled_contacts USING btree (ends_at, scheduled_contact_id) WHERE (((lifecycle_state)::text = 'scheduled'::text) AND (ends_at IS NOT NULL));

--
-- Name: scheduled_contacts_scope_idx; Type: INDEX; Schema: contacts; Owner: -
--

CREATE UNIQUE INDEX scheduled_contacts_scope_idx ON contacts.scheduled_contacts USING btree (mission_id, scheduled_contact_id);

--
-- Name: provider_change_approvals provider_change_approvals_append_only_rows; Type: TRIGGER; Schema: contacts; Owner: -
--

CREATE TRIGGER provider_change_approvals_append_only_rows BEFORE DELETE OR UPDATE ON contacts.provider_change_approvals FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: provider_change_approvals provider_change_approvals_append_only_truncate; Type: TRIGGER; Schema: contacts; Owner: -
--

CREATE TRIGGER provider_change_approvals_append_only_truncate BEFORE TRUNCATE ON contacts.provider_change_approvals FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: contact_actions sync_organization_id_from_mission; Type: TRIGGER; Schema: contacts; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON contacts.contact_actions FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: realized_contacts sync_organization_id_from_mission; Type: TRIGGER; Schema: contacts; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON contacts.realized_contacts FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: scheduled_contacts sync_organization_id_from_mission; Type: TRIGGER; Schema: contacts; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON contacts.scheduled_contacts FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: contact_actions contact_actions_org_mission_fk; Type: FK CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.contact_actions
    ADD CONSTRAINT contact_actions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: provider_change_approvals provider_change_approvals_change_fk; Type: FK CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.provider_change_approvals
    ADD CONSTRAINT provider_change_approvals_change_fk FOREIGN KEY (provider_reservation_change_id) REFERENCES contacts.provider_reservation_changes(provider_reservation_change_id);

--
-- Name: provider_reservation_changes provider_reservation_changes_reservation_fk; Type: FK CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.provider_reservation_changes
    ADD CONSTRAINT provider_reservation_changes_reservation_fk FOREIGN KEY (provider_reservation_id) REFERENCES contacts.provider_reservations(provider_reservation_id);

--
-- Name: provider_reservations provider_reservations_account_version_fk; Type: FK CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.provider_reservations
    ADD CONSTRAINT provider_reservations_account_version_fk FOREIGN KEY (organization_id, provider_account_id, provider_account_version) REFERENCES ground_network.provider_account_versions(organization_id, provider_account_id, version);

--
-- Name: provider_reservations provider_reservations_grant_version_fk; Type: FK CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.provider_reservations
    ADD CONSTRAINT provider_reservations_grant_version_fk FOREIGN KEY (organization_id, mission_id, provider_account_grant_id, provider_account_grant_version) REFERENCES ground_network.provider_account_grants(organization_id, mission_id, provider_account_grant_id, version);

--
-- Name: provider_reservations provider_reservations_mission_provider_fk; Type: FK CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.provider_reservations
    ADD CONSTRAINT provider_reservations_mission_provider_fk FOREIGN KEY (mission_id, provider_id, provider_version) REFERENCES ground_network.mission_providers(mission_id, provider_id, version);

--
-- Name: provider_reservations provider_reservations_transport_fk; Type: FK CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.provider_reservations
    ADD CONSTRAINT provider_reservations_transport_fk FOREIGN KEY (mission_id, transport_id, transport_version) REFERENCES ground_network.comms_transports(mission_id, transport_id, version);

--
-- Name: realized_contacts realized_contacts_org_mission_fk; Type: FK CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.realized_contacts
    ADD CONSTRAINT realized_contacts_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: scheduled_contact_revisions scheduled_contact_revisions_change_fk; Type: FK CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.scheduled_contact_revisions
    ADD CONSTRAINT scheduled_contact_revisions_change_fk FOREIGN KEY (provider_reservation_change_id) REFERENCES contacts.provider_reservation_changes(provider_reservation_change_id);

--
-- Name: scheduled_contact_revisions scheduled_contact_revisions_contact_fk; Type: FK CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.scheduled_contact_revisions
    ADD CONSTRAINT scheduled_contact_revisions_contact_fk FOREIGN KEY (scheduled_contact_id) REFERENCES contacts.scheduled_contacts(scheduled_contact_id);

--
-- Name: scheduled_contacts scheduled_contacts_org_mission_fk; Type: FK CONSTRAINT; Schema: contacts; Owner: -
--

ALTER TABLE ONLY contacts.scheduled_contacts
    ADD CONSTRAINT scheduled_contacts_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- PostgreSQL database dump complete
--


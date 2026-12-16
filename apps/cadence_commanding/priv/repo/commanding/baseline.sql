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
-- Name: commanding; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA commanding;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: command_approvals; Type: TABLE; Schema: commanding; Owner: -
--

CREATE TABLE commanding.command_approvals (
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
-- Name: command_drafts; Type: TABLE; Schema: commanding; Owner: -
--

CREATE TABLE commanding.command_drafts (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision integer NOT NULL,
    document jsonb NOT NULL,
    catalog_revision_id character varying(255) COLLATE pg_catalog."C",
    saved_at timestamp without time zone NOT NULL
);

--
-- Name: command_group_events; Type: TABLE; Schema: commanding; Owner: -
--

CREATE TABLE commanding.command_group_events (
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
-- Name: command_groups; Type: TABLE; Schema: commanding; Owner: -
--

CREATE TABLE commanding.command_groups (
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
-- Name: command_queue_entries; Type: TABLE; Schema: commanding; Owner: -
--

CREATE TABLE commanding.command_queue_entries (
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
-- Name: command_release_attempts; Type: TABLE; Schema: commanding; Owner: -
--

CREATE TABLE commanding.command_release_attempts (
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
-- Name: command_requests; Type: TABLE; Schema: commanding; Owner: -
--

CREATE TABLE commanding.command_requests (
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
-- Name: command_verifier_instances; Type: TABLE; Schema: commanding; Owner: -
--

CREATE TABLE commanding.command_verifier_instances (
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
-- Name: command_approvals command_approvals_org_scope_idx_uniq; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_approvals
    ADD CONSTRAINT command_approvals_org_scope_idx_uniq UNIQUE (organization_id, mission_id, command_approval_id);

--
-- Name: command_approvals command_approvals_pkey; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_approvals
    ADD CONSTRAINT command_approvals_pkey PRIMARY KEY (command_approval_id);

--
-- Name: command_approvals command_approvals_scope_idx_uniq; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_approvals
    ADD CONSTRAINT command_approvals_scope_idx_uniq UNIQUE (mission_id, command_approval_id);

--
-- Name: command_group_events command_group_events_pkey; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_group_events
    ADD CONSTRAINT command_group_events_pkey PRIMARY KEY (event_id);

--
-- Name: command_groups command_groups_pkey; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_groups
    ADD CONSTRAINT command_groups_pkey PRIMARY KEY (command_group_id);

--
-- Name: command_queue_entries command_queue_entries_org_scope_idx_uniq; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_queue_entries
    ADD CONSTRAINT command_queue_entries_org_scope_idx_uniq UNIQUE (organization_id, mission_id, command_queue_entry_id);

--
-- Name: command_queue_entries command_queue_entries_pkey; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_queue_entries
    ADD CONSTRAINT command_queue_entries_pkey PRIMARY KEY (command_queue_entry_id);

--
-- Name: command_queue_entries command_queue_entries_request_org_scope_idx_uniq; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_queue_entries
    ADD CONSTRAINT command_queue_entries_request_org_scope_idx_uniq UNIQUE (organization_id, mission_id, command_request_id);

--
-- Name: command_queue_entries command_queue_entries_scope_idx_uniq; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_queue_entries
    ADD CONSTRAINT command_queue_entries_scope_idx_uniq UNIQUE (mission_id, command_queue_entry_id);

--
-- Name: command_release_attempts command_release_attempts_pkey; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_release_attempts
    ADD CONSTRAINT command_release_attempts_pkey PRIMARY KEY (command_release_attempt_id);

--
-- Name: command_requests command_requests_org_scope_idx_uniq; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_requests
    ADD CONSTRAINT command_requests_org_scope_idx_uniq UNIQUE (organization_id, mission_id, command_request_id);

--
-- Name: command_requests command_requests_pkey; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_requests
    ADD CONSTRAINT command_requests_pkey PRIMARY KEY (command_request_id);

--
-- Name: command_verifier_instances command_verifier_instances_pkey; Type: CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_verifier_instances
    ADD CONSTRAINT command_verifier_instances_pkey PRIMARY KEY (command_verifier_instance_id);

--
-- Name: command_approvals_organization_id_decided_at_DESC_command_appro; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX "command_approvals_organization_id_decided_at_DESC_command_appro" ON commanding.command_approvals USING btree (organization_id, decided_at DESC, command_approval_id DESC);

--
-- Name: command_approvals_organization_id_mission_id_command_request_id; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_approvals_organization_id_mission_id_command_request_id ON commanding.command_approvals USING btree (organization_id, mission_id, command_request_id, decided_at);

--
-- Name: command_drafts_owner_index; Type: INDEX; Schema: commanding; Owner: -
--

CREATE UNIQUE INDEX command_drafts_owner_index ON commanding.command_drafts USING btree (organization_id, mission_id, user_id);

--
-- Name: command_group_events_command_group_id_at_index; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_group_events_command_group_id_at_index ON commanding.command_group_events USING btree (command_group_id, at);

--
-- Name: command_groups_mission_id_state_index; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_groups_mission_id_state_index ON commanding.command_groups USING btree (mission_id, state);

--
-- Name: command_groups_operation_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE UNIQUE INDEX command_groups_operation_idx ON commanding.command_groups USING btree (mission_id, operation_id) WHERE (operation_id IS NOT NULL);

--
-- Name: command_queue_entries_active_release_attempt_id_index; Type: INDEX; Schema: commanding; Owner: -
--

CREATE UNIQUE INDEX command_queue_entries_active_release_attempt_id_index ON commanding.command_queue_entries USING btree (active_release_attempt_id) WHERE (active_release_attempt_id IS NOT NULL);

--
-- Name: command_queue_entries_lane_sequence_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_queue_entries_lane_sequence_idx ON commanding.command_queue_entries USING btree (organization_id, mission_id, queue_lane_key, queue_sequence);

--
-- Name: command_queue_entries_organization_id_mission_id_queue_lane_key; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_queue_entries_organization_id_mission_id_queue_lane_key ON commanding.command_queue_entries USING btree (organization_id, mission_id, queue_lane_key, lifecycle_state, priority, queue_sequence);

--
-- Name: command_queue_entries_organization_id_mission_id_source_endpoin; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_queue_entries_organization_id_mission_id_source_endpoin ON commanding.command_queue_entries USING btree (organization_id, mission_id, source_endpoint_ref);

--
-- Name: command_release_attempts_contact_org_scope_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_release_attempts_contact_org_scope_idx ON commanding.command_release_attempts USING btree (organization_id, mission_id, realized_contact_id);

--
-- Name: command_release_attempts_queue_entry_org_scope_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_release_attempts_queue_entry_org_scope_idx ON commanding.command_release_attempts USING btree (organization_id, mission_id, command_queue_entry_id);

--
-- Name: command_release_attempts_request_org_scope_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_release_attempts_request_org_scope_idx ON commanding.command_release_attempts USING btree (organization_id, mission_id, command_request_id);

--
-- Name: command_release_attempts_scope_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE UNIQUE INDEX command_release_attempts_scope_idx ON commanding.command_release_attempts USING btree (mission_id, command_release_attempt_id);

--
-- Name: command_requests_group_member_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE UNIQUE INDEX command_requests_group_member_idx ON commanding.command_requests USING btree (command_group_id, group_target_index, group_position);

--
-- Name: command_requests_organization_id_mission_id_requested_at_index; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_requests_organization_id_mission_id_requested_at_index ON commanding.command_requests USING btree (organization_id, mission_id, requested_at);

--
-- Name: command_requests_organization_id_mission_id_source_endpoint_ref; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_requests_organization_id_mission_id_source_endpoint_ref ON commanding.command_requests USING btree (organization_id, mission_id, source_endpoint_ref);

--
-- Name: command_verifier_instances_lane_state_org_scope_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_verifier_instances_lane_state_org_scope_idx ON commanding.command_verifier_instances USING btree (organization_id, mission_id, source_endpoint_ref, lifecycle_state);

--
-- Name: command_verifier_instances_release_org_scope_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_verifier_instances_release_org_scope_idx ON commanding.command_verifier_instances USING btree (organization_id, mission_id, command_release_attempt_id);

--
-- Name: command_verifier_instances_request_org_scope_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_verifier_instances_request_org_scope_idx ON commanding.command_verifier_instances USING btree (organization_id, mission_id, command_request_id);

--
-- Name: command_verifier_instances_scope_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE UNIQUE INDEX command_verifier_instances_scope_idx ON commanding.command_verifier_instances USING btree (mission_id, command_verifier_instance_id);

--
-- Name: command_verifier_instances_timeout_org_scope_idx; Type: INDEX; Schema: commanding; Owner: -
--

CREATE INDEX command_verifier_instances_timeout_org_scope_idx ON commanding.command_verifier_instances USING btree (organization_id, mission_id, lifecycle_state, timeout_at);

--
-- Name: command_approvals command_approvals_append_only_rows; Type: TRIGGER; Schema: commanding; Owner: -
--

CREATE TRIGGER command_approvals_append_only_rows BEFORE DELETE OR UPDATE ON commanding.command_approvals FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: command_approvals command_approvals_append_only_truncate; Type: TRIGGER; Schema: commanding; Owner: -
--

CREATE TRIGGER command_approvals_append_only_truncate BEFORE TRUNCATE ON commanding.command_approvals FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: command_approvals sync_organization_id_from_mission; Type: TRIGGER; Schema: commanding; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON commanding.command_approvals FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: command_group_events sync_organization_id_from_mission; Type: TRIGGER; Schema: commanding; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON commanding.command_group_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: command_groups sync_organization_id_from_mission; Type: TRIGGER; Schema: commanding; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON commanding.command_groups FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: command_queue_entries sync_organization_id_from_mission; Type: TRIGGER; Schema: commanding; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON commanding.command_queue_entries FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: command_requests sync_organization_id_from_mission; Type: TRIGGER; Schema: commanding; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON commanding.command_requests FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: command_approvals command_approvals_org_mission_fk; Type: FK CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_approvals
    ADD CONSTRAINT command_approvals_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: command_approvals command_approvals_request_fk; Type: FK CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_approvals
    ADD CONSTRAINT command_approvals_request_fk FOREIGN KEY (organization_id, mission_id, command_request_id) REFERENCES commanding.command_requests(organization_id, mission_id, command_request_id);

--
-- Name: command_group_events command_group_events_command_group_id_fkey; Type: FK CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_group_events
    ADD CONSTRAINT command_group_events_command_group_id_fkey FOREIGN KEY (command_group_id) REFERENCES commanding.command_groups(command_group_id) ON DELETE CASCADE;

--
-- Name: command_queue_entries command_queue_entries_org_mission_fk; Type: FK CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_queue_entries
    ADD CONSTRAINT command_queue_entries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: command_queue_entries command_queue_entries_request_fk; Type: FK CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_queue_entries
    ADD CONSTRAINT command_queue_entries_request_fk FOREIGN KEY (organization_id, mission_id, command_request_id) REFERENCES commanding.command_requests(organization_id, mission_id, command_request_id);

--
-- Name: command_requests command_requests_command_group_fk; Type: FK CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_requests
    ADD CONSTRAINT command_requests_command_group_fk FOREIGN KEY (command_group_id) REFERENCES commanding.command_groups(command_group_id);

--
-- Name: command_requests command_requests_org_mission_fk; Type: FK CONSTRAINT; Schema: commanding; Owner: -
--

ALTER TABLE ONLY commanding.command_requests
    ADD CONSTRAINT command_requests_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- PostgreSQL database dump complete
--


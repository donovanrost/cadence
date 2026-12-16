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
-- Name: data_connections; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA data_connections;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: data_source_binding_events; Type: TABLE; Schema: data_connections; Owner: -
--

CREATE TABLE data_connections.data_source_binding_events (
    data_binding_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) COLLATE pg_catalog."C",
    event_type character varying(255) NOT NULL,
    previous_status character varying(255),
    current_status character varying(255) NOT NULL,
    previous_binding_version integer,
    current_binding_version integer NOT NULL,
    previous_logical_source character varying(255),
    current_logical_source character varying(255) NOT NULL,
    previous_realm character varying(255),
    current_realm character varying(255) NOT NULL,
    previous_data_source_id character varying(255) COLLATE pg_catalog."C",
    current_data_source_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    previous_dataset character varying(255),
    current_dataset character varying(255),
    previous_priority integer,
    current_priority integer NOT NULL,
    previous_active_from timestamp without time zone,
    current_active_from timestamp without time zone,
    previous_active_to timestamp without time zone,
    current_active_to timestamp without time zone,
    actor_id character varying(255) COLLATE pg_catalog."C",
    occurred_at timestamp without time zone NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: data_source_bindings; Type: TABLE; Schema: data_connections; Owner: -
--

CREATE TABLE data_connections.data_source_bindings (
    binding_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) COLLATE pg_catalog."C",
    realm character varying(255) NOT NULL,
    logical_source character varying(255) NOT NULL,
    data_source_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    dataset character varying(255),
    priority integer DEFAULT 0 NOT NULL,
    active_from timestamp without time zone,
    active_to timestamp without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    status character varying(255) DEFAULT 'active'::character varying NOT NULL,
    binding_version integer DEFAULT 1 NOT NULL,
    current_event_id character varying(255) COLLATE pg_catalog."C",
    disabled_at timestamp without time zone,
    superseded_at timestamp without time zone
);

--
-- Name: data_source_credential_events; Type: TABLE; Schema: data_connections; Owner: -
--

CREATE TABLE data_connections.data_source_credential_events (
    source_credential_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    credentials_ref character varying(255) NOT NULL,
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) COLLATE pg_catalog."C",
    data_source_id character varying(255) COLLATE pg_catalog."C",
    event_type character varying(255) NOT NULL,
    previous_status character varying(255),
    current_status character varying(255) NOT NULL,
    previous_credential_version integer,
    current_credential_version integer NOT NULL,
    actor_id character varying(255) COLLATE pg_catalog."C",
    occurred_at timestamp without time zone NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: data_source_credential_references; Type: TABLE; Schema: data_connections; Owner: -
--

CREATE TABLE data_connections.data_source_credential_references (
    credentials_ref character varying(255) NOT NULL,
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) COLLATE pg_catalog."C",
    data_source_id character varying(255) COLLATE pg_catalog."C",
    owner character varying(255) NOT NULL,
    kind character varying(255) NOT NULL,
    provider character varying(255),
    status character varying(255) NOT NULL,
    credential_version integer DEFAULT 1 NOT NULL,
    current_event_id character varying(255) COLLATE pg_catalog."C",
    last_rotated_at timestamp without time zone,
    disabled_at timestamp without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: data_source_definition_events; Type: TABLE; Schema: data_connections; Owner: -
--

CREATE TABLE data_connections.data_source_definition_events (
    data_source_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    data_source_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) COLLATE pg_catalog."C",
    event_type character varying(255) NOT NULL,
    previous_owner character varying(255),
    current_owner character varying(255) NOT NULL,
    previous_kind character varying(255),
    current_kind character varying(255) NOT NULL,
    previous_adapter character varying(255),
    current_adapter character varying(255),
    previous_isolation_level character varying(255),
    current_isolation_level character varying(255) NOT NULL,
    previous_credentials_ref character varying(255),
    current_credentials_ref character varying(255),
    previous_capabilities jsonb,
    current_capabilities jsonb DEFAULT '{}'::jsonb NOT NULL,
    previous_metadata jsonb,
    current_metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    actor_id character varying(255) COLLATE pg_catalog."C",
    occurred_at timestamp without time zone NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    previous_status character varying(255),
    current_status character varying(255) DEFAULT 'active'::character varying NOT NULL
);

--
-- Name: data_source_definitions; Type: TABLE; Schema: data_connections; Owner: -
--

CREATE TABLE data_connections.data_source_definitions (
    data_source_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    owner character varying(255) NOT NULL,
    kind character varying(255) NOT NULL,
    adapter character varying(255),
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) COLLATE pg_catalog."C",
    isolation_level character varying(255) NOT NULL,
    capabilities jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    credentials_ref character varying(255),
    status character varying(255) DEFAULT 'active'::character varying NOT NULL,
    current_event_id character varying(255) COLLATE pg_catalog."C",
    disabled_at timestamp without time zone
);

--
-- Name: data_source_health_events; Type: TABLE; Schema: data_connections; Owner: -
--

CREATE TABLE data_connections.data_source_health_events (
    source_health_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_health_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    logical_source character varying(255) NOT NULL,
    data_source_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_binding_id character varying(255) COLLATE pg_catalog."C",
    realm character varying(255),
    replay_run_id character varying(255) COLLATE pg_catalog."C",
    dataset character varying(255),
    event_type character varying(255) NOT NULL,
    source_health character varying(255) NOT NULL,
    previous_source_health character varying(255),
    reason character varying(255),
    observed_at timestamp without time zone NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: data_source_health_statuses; Type: TABLE; Schema: data_connections; Owner: -
--

CREATE TABLE data_connections.data_source_health_statuses (
    source_health_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_health_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    logical_source character varying(255) NOT NULL,
    data_source_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_binding_id character varying(255) COLLATE pg_catalog."C",
    realm character varying(255),
    replay_run_id character varying(255) COLLATE pg_catalog."C",
    dataset character varying(255),
    event_type character varying(255) NOT NULL,
    source_health character varying(255) NOT NULL,
    previous_source_health character varying(255),
    reason character varying(255),
    observed_at timestamp without time zone NOT NULL,
    last_seen_at timestamp without time zone NOT NULL,
    transition_count integer DEFAULT 1 NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: data_source_watermark_events; Type: TABLE; Schema: data_connections; Owner: -
--

CREATE TABLE data_connections.data_source_watermark_events (
    source_watermark_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_watermark_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    logical_source character varying(255) NOT NULL,
    data_source_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_binding_id character varying(255) COLLATE pg_catalog."C",
    realm character varying(255),
    replay_run_id character varying(255) COLLATE pg_catalog."C",
    dataset character varying(255),
    event_type character varying(255) NOT NULL,
    complete_through timestamp without time zone,
    previous_complete_through timestamp without time zone,
    latest_receipt_time timestamp without time zone,
    previous_latest_receipt_time timestamp without time zone,
    retention_starts_at timestamp without time zone,
    previous_retention_starts_at timestamp without time zone,
    sample_count integer,
    confidence character varying(255) NOT NULL,
    reason character varying(255),
    observed_at timestamp without time zone NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: data_source_watermark_statuses; Type: TABLE; Schema: data_connections; Owner: -
--

CREATE TABLE data_connections.data_source_watermark_statuses (
    source_watermark_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_watermark_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    logical_source character varying(255) NOT NULL,
    data_source_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_binding_id character varying(255) COLLATE pg_catalog."C",
    realm character varying(255),
    replay_run_id character varying(255) COLLATE pg_catalog."C",
    dataset character varying(255),
    event_type character varying(255) NOT NULL,
    complete_through timestamp without time zone,
    previous_complete_through timestamp without time zone,
    latest_receipt_time timestamp without time zone,
    previous_latest_receipt_time timestamp without time zone,
    retention_starts_at timestamp without time zone,
    previous_retention_starts_at timestamp without time zone,
    sample_count integer,
    confidence character varying(255) NOT NULL,
    reason character varying(255),
    observed_at timestamp without time zone NOT NULL,
    last_seen_at timestamp without time zone NOT NULL,
    transition_count integer DEFAULT 1 NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: data_source_binding_events data_source_binding_events_pkey; Type: CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_binding_events
    ADD CONSTRAINT data_source_binding_events_pkey PRIMARY KEY (data_binding_event_id);

--
-- Name: data_source_bindings data_source_bindings_pkey; Type: CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_bindings
    ADD CONSTRAINT data_source_bindings_pkey PRIMARY KEY (binding_id);

--
-- Name: data_source_credential_events data_source_credential_events_pkey; Type: CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_credential_events
    ADD CONSTRAINT data_source_credential_events_pkey PRIMARY KEY (source_credential_event_id);

--
-- Name: data_source_credential_references data_source_credential_references_pkey; Type: CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_credential_references
    ADD CONSTRAINT data_source_credential_references_pkey PRIMARY KEY (credentials_ref);

--
-- Name: data_source_definition_events data_source_definition_events_pkey; Type: CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_definition_events
    ADD CONSTRAINT data_source_definition_events_pkey PRIMARY KEY (data_source_event_id);

--
-- Name: data_source_definitions data_source_definitions_pkey; Type: CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_definitions
    ADD CONSTRAINT data_source_definitions_pkey PRIMARY KEY (data_source_id);

--
-- Name: data_source_health_events data_source_health_events_pkey; Type: CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_health_events
    ADD CONSTRAINT data_source_health_events_pkey PRIMARY KEY (source_health_event_id);

--
-- Name: data_source_health_statuses data_source_health_statuses_pkey; Type: CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_health_statuses
    ADD CONSTRAINT data_source_health_statuses_pkey PRIMARY KEY (source_health_key);

--
-- Name: data_source_watermark_events data_source_watermark_events_pkey; Type: CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_watermark_events
    ADD CONSTRAINT data_source_watermark_events_pkey PRIMARY KEY (source_watermark_event_id);

--
-- Name: data_source_watermark_statuses data_source_watermark_statuses_pkey; Type: CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_watermark_statuses
    ADD CONSTRAINT data_source_watermark_statuses_pkey PRIMARY KEY (source_watermark_key);

--
-- Name: data_source_binding_events_binding_time_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_binding_events_binding_time_idx ON data_connections.data_source_binding_events USING btree (binding_id, occurred_at);

--
-- Name: data_source_binding_events_current_source_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_binding_events_current_source_idx ON data_connections.data_source_binding_events USING btree (current_data_source_id);

--
-- Name: data_source_binding_events_scope_type_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_binding_events_scope_type_idx ON data_connections.data_source_binding_events USING btree (organization_id, mission_id, event_type);

--
-- Name: data_source_bindings_data_source_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_bindings_data_source_idx ON data_connections.data_source_bindings USING btree (data_source_id);

--
-- Name: data_source_bindings_resolution_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_bindings_resolution_idx ON data_connections.data_source_bindings USING btree (organization_id, mission_id, realm, logical_source);

--
-- Name: data_source_bindings_status_scope_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_bindings_status_scope_idx ON data_connections.data_source_bindings USING btree (status, organization_id, mission_id);

--
-- Name: data_source_credential_events_ref_time_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_credential_events_ref_time_idx ON data_connections.data_source_credential_events USING btree (credentials_ref, occurred_at);

--
-- Name: data_source_credential_events_scope_type_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_credential_events_scope_type_idx ON data_connections.data_source_credential_events USING btree (organization_id, mission_id, event_type);

--
-- Name: data_source_credentials_data_source_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_credentials_data_source_idx ON data_connections.data_source_credential_references USING btree (data_source_id);

--
-- Name: data_source_credentials_scope_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_credentials_scope_idx ON data_connections.data_source_credential_references USING btree (organization_id, mission_id);

--
-- Name: data_source_definition_events_scope_type_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_definition_events_scope_type_idx ON data_connections.data_source_definition_events USING btree (organization_id, mission_id, event_type);

--
-- Name: data_source_definition_events_source_time_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_definition_events_source_time_idx ON data_connections.data_source_definition_events USING btree (data_source_id, occurred_at);

--
-- Name: data_source_definitions_org_mission_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_definitions_org_mission_idx ON data_connections.data_source_definitions USING btree (organization_id, mission_id);

--
-- Name: data_source_definitions_status_scope_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_definitions_status_scope_idx ON data_connections.data_source_definitions USING btree (status, organization_id, mission_id);

--
-- Name: data_source_health_events_data_source_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_health_events_data_source_idx ON data_connections.data_source_health_events USING btree (data_source_id);

--
-- Name: data_source_health_events_key_observed_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_health_events_key_observed_idx ON data_connections.data_source_health_events USING btree (source_health_key, observed_at);

--
-- Name: data_source_health_events_replay_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_health_events_replay_idx ON data_connections.data_source_health_events USING btree (organization_id, mission_id, replay_run_id);

--
-- Name: data_source_health_events_scope_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_health_events_scope_idx ON data_connections.data_source_health_events USING btree (organization_id, mission_id, logical_source);

--
-- Name: data_source_health_statuses_data_source_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_health_statuses_data_source_idx ON data_connections.data_source_health_statuses USING btree (data_source_id);

--
-- Name: data_source_health_statuses_replay_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_health_statuses_replay_idx ON data_connections.data_source_health_statuses USING btree (organization_id, mission_id, replay_run_id);

--
-- Name: data_source_health_statuses_scope_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_health_statuses_scope_idx ON data_connections.data_source_health_statuses USING btree (organization_id, mission_id, logical_source);

--
-- Name: data_source_watermark_events_data_source_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_watermark_events_data_source_idx ON data_connections.data_source_watermark_events USING btree (data_source_id);

--
-- Name: data_source_watermark_events_key_observed_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_watermark_events_key_observed_idx ON data_connections.data_source_watermark_events USING btree (source_watermark_key, observed_at);

--
-- Name: data_source_watermark_events_observed_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_watermark_events_observed_idx ON data_connections.data_source_watermark_events USING btree (observed_at);

--
-- Name: data_source_watermark_events_replay_run_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_watermark_events_replay_run_idx ON data_connections.data_source_watermark_events USING btree (mission_id, replay_run_id);

--
-- Name: data_source_watermark_events_scope_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_watermark_events_scope_idx ON data_connections.data_source_watermark_events USING btree (organization_id, mission_id, logical_source);

--
-- Name: data_source_watermark_statuses_data_source_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_watermark_statuses_data_source_idx ON data_connections.data_source_watermark_statuses USING btree (data_source_id);

--
-- Name: data_source_watermark_statuses_event_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_watermark_statuses_event_idx ON data_connections.data_source_watermark_statuses USING btree (source_watermark_event_id);

--
-- Name: data_source_watermark_statuses_replay_run_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_watermark_statuses_replay_run_idx ON data_connections.data_source_watermark_statuses USING btree (mission_id, replay_run_id);

--
-- Name: data_source_watermark_statuses_scope_idx; Type: INDEX; Schema: data_connections; Owner: -
--

CREATE INDEX data_source_watermark_statuses_scope_idx ON data_connections.data_source_watermark_statuses USING btree (organization_id, mission_id, logical_source);

--
-- Name: data_source_binding_events data_source_binding_events_binding_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_binding_events
    ADD CONSTRAINT data_source_binding_events_binding_fk FOREIGN KEY (binding_id) REFERENCES data_connections.data_source_bindings(binding_id);

--
-- Name: data_source_binding_events data_source_binding_events_org_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_binding_events
    ADD CONSTRAINT data_source_binding_events_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_binding_events data_source_binding_events_org_mission_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_binding_events
    ADD CONSTRAINT data_source_binding_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: data_source_bindings data_source_bindings_data_source_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_bindings
    ADD CONSTRAINT data_source_bindings_data_source_fk FOREIGN KEY (data_source_id) REFERENCES data_connections.data_source_definitions(data_source_id);

--
-- Name: data_source_bindings data_source_bindings_org_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_bindings
    ADD CONSTRAINT data_source_bindings_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_bindings data_source_bindings_org_mission_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_bindings
    ADD CONSTRAINT data_source_bindings_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: data_source_credential_events data_source_credential_events_org_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_credential_events
    ADD CONSTRAINT data_source_credential_events_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_credential_events data_source_credential_events_org_mission_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_credential_events
    ADD CONSTRAINT data_source_credential_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: data_source_credential_events data_source_credential_events_ref_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_credential_events
    ADD CONSTRAINT data_source_credential_events_ref_fk FOREIGN KEY (credentials_ref) REFERENCES data_connections.data_source_credential_references(credentials_ref);

--
-- Name: data_source_credential_references data_source_credentials_org_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_credential_references
    ADD CONSTRAINT data_source_credentials_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_credential_references data_source_credentials_org_mission_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_credential_references
    ADD CONSTRAINT data_source_credentials_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: data_source_definition_events data_source_definition_events_org_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_definition_events
    ADD CONSTRAINT data_source_definition_events_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_definition_events data_source_definition_events_org_mission_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_definition_events
    ADD CONSTRAINT data_source_definition_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: data_source_definition_events data_source_definition_events_source_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_definition_events
    ADD CONSTRAINT data_source_definition_events_source_fk FOREIGN KEY (data_source_id) REFERENCES data_connections.data_source_definitions(data_source_id);

--
-- Name: data_source_definitions data_source_definitions_credentials_ref_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_definitions
    ADD CONSTRAINT data_source_definitions_credentials_ref_fk FOREIGN KEY (credentials_ref) REFERENCES data_connections.data_source_credential_references(credentials_ref);

--
-- Name: data_source_definitions data_source_definitions_org_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_definitions
    ADD CONSTRAINT data_source_definitions_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_definitions data_source_definitions_org_mission_fk; Type: FK CONSTRAINT; Schema: data_connections; Owner: -
--

ALTER TABLE ONLY data_connections.data_source_definitions
    ADD CONSTRAINT data_source_definitions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- PostgreSQL database dump complete
--


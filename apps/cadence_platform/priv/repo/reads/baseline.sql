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
-- Name: reads; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA reads;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: mission_event_rebuild_runs; Type: TABLE; Schema: reads; Owner: -
--

CREATE TABLE reads.mission_event_rebuild_runs (
    rebuild_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    rebuilt_event_count integer DEFAULT 0 NOT NULL,
    failure_reason jsonb,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: mission_events; Type: TABLE; Schema: reads; Owner: -
--

CREATE TABLE reads.mission_events (
    mission_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    occurred_at timestamp without time zone NOT NULL,
    category character varying(255) NOT NULL,
    kind character varying(255) NOT NULL,
    severity character varying(255),
    status character varying(255),
    title character varying(255) NOT NULL,
    summary character varying(255),
    source_record_kind character varying(255) NOT NULL,
    source_record_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    subject_kind character varying(255),
    subject_id character varying(255) COLLATE pg_catalog."C",
    correlation_key character varying(255) COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255),
    scheduled_contact_id character varying(255) COLLATE pg_catalog."C",
    realized_contact_id character varying(255) COLLATE pg_catalog."C",
    path_id character varying(255) COLLATE pg_catalog."C",
    capability_instance_id character varying(255) COLLATE pg_catalog."C",
    activation_id character varying(255) COLLATE pg_catalog."C",
    actor_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: mission_event_rebuild_runs mission_event_rebuild_runs_pkey; Type: CONSTRAINT; Schema: reads; Owner: -
--

ALTER TABLE ONLY reads.mission_event_rebuild_runs
    ADD CONSTRAINT mission_event_rebuild_runs_pkey PRIMARY KEY (rebuild_run_id);

--
-- Name: mission_events mission_events_pkey; Type: CONSTRAINT; Schema: reads; Owner: -
--

ALTER TABLE ONLY reads.mission_events
    ADD CONSTRAINT mission_events_pkey PRIMARY KEY (mission_event_id);

--
-- Name: mission_event_rebuild_runs_mission_id_started_at_index; Type: INDEX; Schema: reads; Owner: -
--

CREATE INDEX mission_event_rebuild_runs_mission_id_started_at_index ON reads.mission_event_rebuild_runs USING btree (mission_id, started_at);

--
-- Name: mission_events_mission_id_capability_instance_id_occurred_at_in; Type: INDEX; Schema: reads; Owner: -
--

CREATE INDEX mission_events_mission_id_capability_instance_id_occurred_at_in ON reads.mission_events USING btree (mission_id, capability_instance_id, occurred_at);

--
-- Name: mission_events_mission_id_category_occurred_at_index; Type: INDEX; Schema: reads; Owner: -
--

CREATE INDEX mission_events_mission_id_category_occurred_at_index ON reads.mission_events USING btree (mission_id, category, occurred_at);

--
-- Name: mission_events_mission_id_kind_occurred_at_index; Type: INDEX; Schema: reads; Owner: -
--

CREATE INDEX mission_events_mission_id_kind_occurred_at_index ON reads.mission_events USING btree (mission_id, kind, occurred_at);

--
-- Name: mission_events_mission_id_occurred_at_mission_event_id_index; Type: INDEX; Schema: reads; Owner: -
--

CREATE INDEX mission_events_mission_id_occurred_at_mission_event_id_index ON reads.mission_events USING btree (mission_id, occurred_at, mission_event_id);

--
-- Name: mission_events_mission_id_path_id_occurred_at_index; Type: INDEX; Schema: reads; Owner: -
--

CREATE INDEX mission_events_mission_id_path_id_occurred_at_index ON reads.mission_events USING btree (mission_id, path_id, occurred_at);

--
-- Name: mission_events_mission_id_realized_contact_id_occurred_at_index; Type: INDEX; Schema: reads; Owner: -
--

CREATE INDEX mission_events_mission_id_realized_contact_id_occurred_at_index ON reads.mission_events USING btree (mission_id, realized_contact_id, occurred_at);

--
-- Name: mission_events_mission_id_scheduled_contact_id_occurred_at_inde; Type: INDEX; Schema: reads; Owner: -
--

CREATE INDEX mission_events_mission_id_scheduled_contact_id_occurred_at_inde ON reads.mission_events USING btree (mission_id, scheduled_contact_id, occurred_at);

--
-- Name: mission_events_mission_id_severity_occurred_at_index; Type: INDEX; Schema: reads; Owner: -
--

CREATE INDEX mission_events_mission_id_severity_occurred_at_index ON reads.mission_events USING btree (mission_id, severity, occurred_at);

--
-- Name: mission_events_mission_id_source_endpoint_ref_occurred_at_index; Type: INDEX; Schema: reads; Owner: -
--

CREATE INDEX mission_events_mission_id_source_endpoint_ref_occurred_at_index ON reads.mission_events USING btree (mission_id, source_endpoint_ref, occurred_at);

--
-- Name: mission_events_mission_id_source_record_kind_source_record_id_i; Type: INDEX; Schema: reads; Owner: -
--

CREATE UNIQUE INDEX mission_events_mission_id_source_record_kind_source_record_id_i ON reads.mission_events USING btree (mission_id, source_record_kind, source_record_id);

--
-- Name: mission_events_mission_id_spacecraft_id_occurred_at_index; Type: INDEX; Schema: reads; Owner: -
--

CREATE INDEX mission_events_mission_id_spacecraft_id_occurred_at_index ON reads.mission_events USING btree (mission_id, spacecraft_id, occurred_at);

--
-- Name: mission_event_rebuild_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: reads; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON reads.mission_event_rebuild_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_events sync_organization_id_from_mission; Type: TRIGGER; Schema: reads; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON reads.mission_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_event_rebuild_runs mission_event_rebuild_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: reads; Owner: -
--

ALTER TABLE ONLY reads.mission_event_rebuild_runs
    ADD CONSTRAINT mission_event_rebuild_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_events mission_events_org_mission_fk; Type: FK CONSTRAINT; Schema: reads; Owner: -
--

ALTER TABLE ONLY reads.mission_events
    ADD CONSTRAINT mission_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- PostgreSQL database dump complete
--


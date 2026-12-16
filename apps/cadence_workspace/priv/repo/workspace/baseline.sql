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
-- Name: workspace; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA workspace;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: dashboard_deployments; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.dashboard_deployments (
    dashboard_deployment_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    dashboard_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    dashboard_version integer NOT NULL,
    environment character varying(255) NOT NULL,
    artifact_digest character varying(255) NOT NULL,
    status character varying(255) NOT NULL,
    created_by character varying(255),
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: dashboard_investigation_presets; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.dashboard_investigation_presets (
    dashboard_investigation_preset_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    dashboard_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    name character varying(255) NOT NULL,
    description character varying(255),
    schema character varying(255) NOT NULL,
    preset_kind character varying(255) NOT NULL,
    runtime_query jsonb DEFAULT '{}'::jsonb NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    primary_data_view character varying(255),
    compare_data_view character varying(255),
    affected_placement_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    created_by character varying(255),
    updated_by character varying(255),
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: dashboard_library_items; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.dashboard_library_items (
    dashboard_library_item_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    name character varying(255) NOT NULL,
    description text,
    latest_version integer DEFAULT 1 NOT NULL,
    created_by character varying(255),
    updated_by character varying(255),
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    retired_at timestamp without time zone,
    retired_by character varying(255)
);

--
-- Name: dashboard_library_versions; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.dashboard_library_versions (
    dashboard_library_version_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    dashboard_library_item_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    widget_definition jsonb NOT NULL,
    compatibility jsonb DEFAULT '{}'::jsonb NOT NULL,
    change_summary text,
    created_by character varying(255),
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: dashboard_lifecycle_events; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.dashboard_lifecycle_events (
    dashboard_lifecycle_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    dashboard_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    event_type character varying(255) NOT NULL,
    dashboard_version integer,
    previous_lifecycle_state character varying(255),
    current_lifecycle_state character varying(255),
    previous_published_version integer,
    current_published_version integer,
    actor_id character varying(255) COLLATE pg_catalog."C",
    occurred_at timestamp without time zone NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: dashboard_playlists; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.dashboard_playlists (
    dashboard_playlist_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    name character varying(255) NOT NULL,
    description text,
    dashboard_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    dwell_seconds integer DEFAULT 30 NOT NULL,
    wallboard_mode boolean DEFAULT false NOT NULL,
    created_by character varying(255),
    updated_by character varying(255),
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: dashboard_shares; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.dashboard_shares (
    dashboard_share_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    dashboard_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    created_by character varying(255),
    access_policy character varying(255) DEFAULT 'mission_member'::character varying NOT NULL,
    data_visibility character varying(255) DEFAULT 'authorized_runtime_data'::character varying NOT NULL,
    runtime_context jsonb DEFAULT '{}'::jsonb NOT NULL,
    expires_at timestamp without time zone,
    revoked_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    revoked_by character varying(255)
);

--
-- Name: dashboard_snapshots; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.dashboard_snapshots (
    dashboard_snapshot_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    dashboard_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    dashboard_version integer NOT NULL,
    created_by character varying(255),
    runtime_context jsonb DEFAULT '{}'::jsonb NOT NULL,
    data_semantics character varying(255) NOT NULL,
    data_visibility character varying(255) DEFAULT 'authorized_runtime_data'::character varying NOT NULL,
    document jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    deleted_at timestamp without time zone,
    deleted_by character varying(255)
);

--
-- Name: dashboard_user_preferences; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.dashboard_user_preferences (
    dashboard_user_preference_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    dashboard_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    starred boolean DEFAULT false NOT NULL,
    last_viewed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: dashboard_versions; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.dashboard_versions (
    dashboard_version_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    dashboard_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    document jsonb NOT NULL,
    snapshot_kind character varying(255) NOT NULL,
    parent_version integer,
    based_on_version integer,
    schema_version integer DEFAULT 1 NOT NULL,
    change_summary text,
    created_by character varying(255),
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: dashboards; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.dashboards (
    dashboard_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    name character varying(255) NOT NULL,
    description text,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    document jsonb DEFAULT '{}'::jsonb NOT NULL,
    lock_version integer DEFAULT 1 NOT NULL,
    latest_version integer,
    draft_version integer,
    published_version integer,
    lifecycle_state character varying(255) DEFAULT 'active'::character varying NOT NULL,
    published_at timestamp without time zone,
    published_by character varying(255)
);

--
-- Name: mission_event_rebuild_runs; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.mission_event_rebuild_runs (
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
-- Name: mission_events; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.mission_events (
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
-- Name: organization_audit_builds; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.organization_audit_builds (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    built_at timestamp without time zone NOT NULL
);

--
-- Name: organization_audit_entries; Type: TABLE; Schema: workspace; Owner: -
--

CREATE TABLE workspace.organization_audit_entries (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    entry_key text NOT NULL COLLATE pg_catalog."C",
    entry_id text NOT NULL COLLATE pg_catalog."C",
    at timestamp without time zone NOT NULL,
    kind character varying(255) NOT NULL,
    action text NOT NULL,
    reason text,
    actor jsonb,
    target jsonb,
    mission jsonb,
    extra bytea,
    scope_mission_id character varying(255) COLLATE pg_catalog."C",
    mission_pos integer NOT NULL,
    source_pos integer NOT NULL,
    seq integer NOT NULL
);

--
-- Name: dashboard_deployments dashboard_deployments_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_deployments
    ADD CONSTRAINT dashboard_deployments_pkey PRIMARY KEY (dashboard_deployment_id);

--
-- Name: dashboard_investigation_presets dashboard_investigation_presets_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_investigation_presets
    ADD CONSTRAINT dashboard_investigation_presets_pkey PRIMARY KEY (dashboard_investigation_preset_id);

--
-- Name: dashboard_library_items dashboard_library_items_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_library_items
    ADD CONSTRAINT dashboard_library_items_pkey PRIMARY KEY (dashboard_library_item_id);

--
-- Name: dashboard_library_versions dashboard_library_versions_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_library_versions
    ADD CONSTRAINT dashboard_library_versions_pkey PRIMARY KEY (dashboard_library_version_id);

--
-- Name: dashboard_lifecycle_events dashboard_lifecycle_events_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_lifecycle_events
    ADD CONSTRAINT dashboard_lifecycle_events_pkey PRIMARY KEY (dashboard_lifecycle_event_id);

--
-- Name: dashboard_playlists dashboard_playlists_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_playlists
    ADD CONSTRAINT dashboard_playlists_pkey PRIMARY KEY (dashboard_playlist_id);

--
-- Name: dashboard_shares dashboard_shares_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_shares
    ADD CONSTRAINT dashboard_shares_pkey PRIMARY KEY (dashboard_share_id);

--
-- Name: dashboard_snapshots dashboard_snapshots_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_snapshots
    ADD CONSTRAINT dashboard_snapshots_pkey PRIMARY KEY (dashboard_snapshot_id);

--
-- Name: dashboard_user_preferences dashboard_user_preferences_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_user_preferences
    ADD CONSTRAINT dashboard_user_preferences_pkey PRIMARY KEY (dashboard_user_preference_id);

--
-- Name: dashboard_versions dashboard_versions_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_versions
    ADD CONSTRAINT dashboard_versions_pkey PRIMARY KEY (dashboard_version_id);

--
-- Name: dashboards dashboards_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboards
    ADD CONSTRAINT dashboards_pkey PRIMARY KEY (dashboard_id);

--
-- Name: mission_event_rebuild_runs mission_event_rebuild_runs_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.mission_event_rebuild_runs
    ADD CONSTRAINT mission_event_rebuild_runs_pkey PRIMARY KEY (rebuild_run_id);

--
-- Name: mission_events mission_events_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.mission_events
    ADD CONSTRAINT mission_events_pkey PRIMARY KEY (mission_event_id);

--
-- Name: organization_audit_builds organization_audit_builds_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.organization_audit_builds
    ADD CONSTRAINT organization_audit_builds_pkey PRIMARY KEY (organization_id);

--
-- Name: organization_audit_entries organization_audit_entries_pkey; Type: CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.organization_audit_entries
    ADD CONSTRAINT organization_audit_entries_pkey PRIMARY KEY (organization_id, entry_key);

--
-- Name: dashboard_deployments_scope_dashboard_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX dashboard_deployments_scope_dashboard_idx ON workspace.dashboard_deployments USING btree (organization_id, mission_id, dashboard_id);

--
-- Name: dashboard_investigation_presets_dashboard_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX dashboard_investigation_presets_dashboard_idx ON workspace.dashboard_investigation_presets USING btree (organization_id, mission_id, dashboard_id, inserted_at);

--
-- Name: dashboard_investigation_presets_dashboard_name_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE UNIQUE INDEX dashboard_investigation_presets_dashboard_name_idx ON workspace.dashboard_investigation_presets USING btree (organization_id, mission_id, dashboard_id, name);

--
-- Name: dashboard_investigation_presets_kind_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX dashboard_investigation_presets_kind_idx ON workspace.dashboard_investigation_presets USING btree (organization_id, mission_id, preset_kind);

--
-- Name: dashboard_library_items_scope_name_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE UNIQUE INDEX dashboard_library_items_scope_name_idx ON workspace.dashboard_library_items USING btree (organization_id, mission_id, name);

--
-- Name: dashboard_library_versions_item_version_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE UNIQUE INDEX dashboard_library_versions_item_version_idx ON workspace.dashboard_library_versions USING btree (dashboard_library_item_id, version);

--
-- Name: dashboard_lifecycle_events_dashboard_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX dashboard_lifecycle_events_dashboard_idx ON workspace.dashboard_lifecycle_events USING btree (organization_id, mission_id, dashboard_id);

--
-- Name: dashboard_lifecycle_events_type_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX dashboard_lifecycle_events_type_idx ON workspace.dashboard_lifecycle_events USING btree (organization_id, mission_id, event_type);

--
-- Name: dashboard_playlists_scope_name_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE UNIQUE INDEX dashboard_playlists_scope_name_idx ON workspace.dashboard_playlists USING btree (organization_id, mission_id, name);

--
-- Name: dashboard_shares_organization_id_mission_id_dashboard_id_index; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX dashboard_shares_organization_id_mission_id_dashboard_id_index ON workspace.dashboard_shares USING btree (organization_id, mission_id, dashboard_id);

--
-- Name: dashboard_snapshots_scope_dashboard_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX dashboard_snapshots_scope_dashboard_idx ON workspace.dashboard_snapshots USING btree (organization_id, mission_id, dashboard_id);

--
-- Name: dashboard_user_preferences_navigation_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX dashboard_user_preferences_navigation_idx ON workspace.dashboard_user_preferences USING btree (organization_id, mission_id, user_id, starred, last_viewed_at);

--
-- Name: dashboard_user_preferences_scope_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE UNIQUE INDEX dashboard_user_preferences_scope_idx ON workspace.dashboard_user_preferences USING btree (organization_id, mission_id, user_id, dashboard_id);

--
-- Name: dashboard_versions_scope_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX dashboard_versions_scope_idx ON workspace.dashboard_versions USING btree (organization_id, mission_id, dashboard_id);

--
-- Name: dashboard_versions_scope_version_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE UNIQUE INDEX dashboard_versions_scope_version_idx ON workspace.dashboard_versions USING btree (organization_id, mission_id, dashboard_id, version);

--
-- Name: dashboards_org_mission_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX dashboards_org_mission_idx ON workspace.dashboards USING btree (organization_id, mission_id);

--
-- Name: dashboards_scope_idx; Type: INDEX; Schema: workspace; Owner: -
--

CREATE UNIQUE INDEX dashboards_scope_idx ON workspace.dashboards USING btree (mission_id, dashboard_id);

--
-- Name: mission_event_rebuild_runs_mission_id_started_at_index; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX mission_event_rebuild_runs_mission_id_started_at_index ON workspace.mission_event_rebuild_runs USING btree (mission_id, started_at);

--
-- Name: mission_events_mission_id_capability_instance_id_occurred_at_in; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX mission_events_mission_id_capability_instance_id_occurred_at_in ON workspace.mission_events USING btree (mission_id, capability_instance_id, occurred_at);

--
-- Name: mission_events_mission_id_category_occurred_at_index; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX mission_events_mission_id_category_occurred_at_index ON workspace.mission_events USING btree (mission_id, category, occurred_at);

--
-- Name: mission_events_mission_id_kind_occurred_at_index; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX mission_events_mission_id_kind_occurred_at_index ON workspace.mission_events USING btree (mission_id, kind, occurred_at);

--
-- Name: mission_events_mission_id_occurred_at_mission_event_id_index; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX mission_events_mission_id_occurred_at_mission_event_id_index ON workspace.mission_events USING btree (mission_id, occurred_at, mission_event_id);

--
-- Name: mission_events_mission_id_path_id_occurred_at_index; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX mission_events_mission_id_path_id_occurred_at_index ON workspace.mission_events USING btree (mission_id, path_id, occurred_at);

--
-- Name: mission_events_mission_id_realized_contact_id_occurred_at_index; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX mission_events_mission_id_realized_contact_id_occurred_at_index ON workspace.mission_events USING btree (mission_id, realized_contact_id, occurred_at);

--
-- Name: mission_events_mission_id_scheduled_contact_id_occurred_at_inde; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX mission_events_mission_id_scheduled_contact_id_occurred_at_inde ON workspace.mission_events USING btree (mission_id, scheduled_contact_id, occurred_at);

--
-- Name: mission_events_mission_id_severity_occurred_at_index; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX mission_events_mission_id_severity_occurred_at_index ON workspace.mission_events USING btree (mission_id, severity, occurred_at);

--
-- Name: mission_events_mission_id_source_endpoint_ref_occurred_at_index; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX mission_events_mission_id_source_endpoint_ref_occurred_at_index ON workspace.mission_events USING btree (mission_id, source_endpoint_ref, occurred_at);

--
-- Name: mission_events_mission_id_source_record_kind_source_record_id_i; Type: INDEX; Schema: workspace; Owner: -
--

CREATE UNIQUE INDEX mission_events_mission_id_source_record_kind_source_record_id_i ON workspace.mission_events USING btree (mission_id, source_record_kind, source_record_id);

--
-- Name: mission_events_mission_id_spacecraft_id_occurred_at_index; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX mission_events_mission_id_spacecraft_id_occurred_at_index ON workspace.mission_events USING btree (mission_id, spacecraft_id, occurred_at);

--
-- Name: organization_audit_entries_page_index; Type: INDEX; Schema: workspace; Owner: -
--

CREATE INDEX organization_audit_entries_page_index ON workspace.organization_audit_entries USING btree (organization_id, at DESC, mission_pos, source_pos, seq);

--
-- Name: dashboard_deployments sync_organization_id_from_mission; Type: TRIGGER; Schema: workspace; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON workspace.dashboard_deployments FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_investigation_presets sync_organization_id_from_mission; Type: TRIGGER; Schema: workspace; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON workspace.dashboard_investigation_presets FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_library_items sync_organization_id_from_mission; Type: TRIGGER; Schema: workspace; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON workspace.dashboard_library_items FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_lifecycle_events sync_organization_id_from_mission; Type: TRIGGER; Schema: workspace; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON workspace.dashboard_lifecycle_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_playlists sync_organization_id_from_mission; Type: TRIGGER; Schema: workspace; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON workspace.dashboard_playlists FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_shares sync_organization_id_from_mission; Type: TRIGGER; Schema: workspace; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON workspace.dashboard_shares FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_snapshots sync_organization_id_from_mission; Type: TRIGGER; Schema: workspace; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON workspace.dashboard_snapshots FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_user_preferences sync_organization_id_from_mission; Type: TRIGGER; Schema: workspace; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON workspace.dashboard_user_preferences FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboards sync_organization_id_from_mission; Type: TRIGGER; Schema: workspace; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON workspace.dashboards FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_event_rebuild_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: workspace; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON workspace.mission_event_rebuild_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_events sync_organization_id_from_mission; Type: TRIGGER; Schema: workspace; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON workspace.mission_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_deployments dashboard_deployments_dashboard_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_deployments
    ADD CONSTRAINT dashboard_deployments_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_deployments dashboard_deployments_org_mission_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_deployments
    ADD CONSTRAINT dashboard_deployments_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_investigation_presets dashboard_investigation_presets_dashboard_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_investigation_presets
    ADD CONSTRAINT dashboard_investigation_presets_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_investigation_presets dashboard_investigation_presets_org_mission_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_investigation_presets
    ADD CONSTRAINT dashboard_investigation_presets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_library_items dashboard_library_items_org_mission_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_library_items
    ADD CONSTRAINT dashboard_library_items_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_library_versions dashboard_library_versions_item_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_library_versions
    ADD CONSTRAINT dashboard_library_versions_item_fk FOREIGN KEY (dashboard_library_item_id) REFERENCES workspace.dashboard_library_items(dashboard_library_item_id) ON DELETE CASCADE;

--
-- Name: dashboard_lifecycle_events dashboard_lifecycle_events_dashboard_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_lifecycle_events
    ADD CONSTRAINT dashboard_lifecycle_events_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_lifecycle_events dashboard_lifecycle_events_org_mission_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_lifecycle_events
    ADD CONSTRAINT dashboard_lifecycle_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_playlists dashboard_playlists_org_mission_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_playlists
    ADD CONSTRAINT dashboard_playlists_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_shares dashboard_shares_dashboard_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_shares
    ADD CONSTRAINT dashboard_shares_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_shares dashboard_shares_org_mission_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_shares
    ADD CONSTRAINT dashboard_shares_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_snapshots dashboard_snapshots_dashboard_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_snapshots
    ADD CONSTRAINT dashboard_snapshots_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_snapshots dashboard_snapshots_org_mission_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_snapshots
    ADD CONSTRAINT dashboard_snapshots_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_user_preferences dashboard_user_preferences_dashboard_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_user_preferences
    ADD CONSTRAINT dashboard_user_preferences_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_user_preferences dashboard_user_preferences_org_mission_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_user_preferences
    ADD CONSTRAINT dashboard_user_preferences_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_user_preferences dashboard_user_preferences_user_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_user_preferences
    ADD CONSTRAINT dashboard_user_preferences_user_fk FOREIGN KEY (user_id) REFERENCES platform.users(user_id) ON DELETE CASCADE;

--
-- Name: dashboard_versions dashboard_versions_dashboard_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboard_versions
    ADD CONSTRAINT dashboard_versions_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboards dashboards_org_mission_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.dashboards
    ADD CONSTRAINT dashboards_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_event_rebuild_runs mission_event_rebuild_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.mission_event_rebuild_runs
    ADD CONSTRAINT mission_event_rebuild_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_events mission_events_org_mission_fk; Type: FK CONSTRAINT; Schema: workspace; Owner: -
--

ALTER TABLE ONLY workspace.mission_events
    ADD CONSTRAINT mission_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- PostgreSQL database dump complete
--


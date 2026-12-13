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
-- Name: platform; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA platform;

--
-- Name: cadence_decision_record_append_only(); Type: FUNCTION; Schema: platform; Owner: -
--

CREATE FUNCTION platform.cadence_decision_record_append_only() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF platform.cadence_decision_record_purge_allowed(current_database()) THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    IF TG_OP = 'UPDATE' THEN RETURN NEW; END IF;
    RETURN NULL;
  END IF;
  RAISE EXCEPTION 'decision records are append-only: % on % refused', TG_OP, TG_TABLE_NAME
    USING ERRCODE = 'raise_exception';
END;
$$;

--
-- Name: cadence_decision_record_purge_allowed(text); Type: FUNCTION; Schema: platform; Owner: -
--

CREATE FUNCTION platform.cadence_decision_record_purge_allowed(database_name text) RETURNS boolean
    LANGUAGE sql STABLE
    AS $$
  SELECT coalesce(current_setting('cadence.decision_record_test_purge', true), '') = 'on'
     AND database_name LIKE 'cadence\_test%'
$$;

--
-- Name: cadence_mission_scope_immutable(); Type: FUNCTION; Schema: platform; Owner: -
--

CREATE FUNCTION platform.cadence_mission_scope_immutable() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF NEW.mission_id IS DISTINCT FROM OLD.mission_id
     OR NEW.organization_id IS DISTINCT FROM OLD.organization_id THEN
    RAISE EXCEPTION 'a mission''s mission_id and organization_id never change (mission %)',
      OLD.mission_id
      USING ERRCODE = 'raise_exception';
  END IF;
  RETURN NEW;
END;
$$;

--
-- Name: cadence_sync_organization_id_from_mission(); Type: FUNCTION; Schema: platform; Owner: -
--

CREATE FUNCTION platform.cadence_sync_organization_id_from_mission() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF NEW.mission_id IS NULL OR NEW.organization_id IS NOT NULL THEN
    RETURN NEW;
  END IF;

  SELECT missions.organization_id
  INTO NEW.organization_id
  FROM platform.missions
  WHERE missions.mission_id = NEW.mission_id;

  RETURN NEW;
END;
$$;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: account_events; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.account_events (
    account_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    action character varying(255) NOT NULL,
    details jsonb DEFAULT '{}'::jsonb NOT NULL,
    occurred_at timestamp without time zone NOT NULL
);

--
-- Name: background_jobs; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.background_jobs (
    job_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    job_type character varying(255) NOT NULL,
    run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    attempt_count integer DEFAULT 0 NOT NULL,
    failure_reason jsonb,
    started_at timestamp without time zone,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    priority smallint DEFAULT 1 NOT NULL
);

--
-- Name: job_outcome_resolutions; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.job_outcome_resolutions (
    item_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    job_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    attempt integer NOT NULL,
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    job_type character varying(255) NOT NULL,
    action character varying(255) NOT NULL,
    actor jsonb NOT NULL,
    note text,
    resolved_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: missions; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.missions (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    slug character varying(255) NOT NULL COLLATE pg_catalog."C",
    display_name character varying(255) NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: notifications; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.notifications (
    notification_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    kind character varying(255) NOT NULL,
    title character varying(255) NOT NULL,
    body character varying(255),
    action_url character varying(255),
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    read_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: operational_events; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.operational_events (
    event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    occurred_at timestamp without time zone NOT NULL,
    recorded_at timestamp without time zone NOT NULL,
    effective_at timestamp without time zone,
    category character varying(255) NOT NULL,
    kind character varying(255) NOT NULL,
    severity character varying(255),
    subject_kind character varying(255),
    subject_id character varying(255) COLLATE pg_catalog."C",
    correlation_id character varying(255) COLLATE pg_catalog."C",
    causation_event_id character varying(255) COLLATE pg_catalog."C",
    source_record_kind character varying(255),
    source_record_id character varying(255) COLLATE pg_catalog."C",
    job_id character varying(255) COLLATE pg_catalog."C",
    replay_run_id character varying(255) COLLATE pg_catalog."C",
    import_run_id character varying(255) COLLATE pg_catalog."C",
    actor_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    scope_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    causality_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    payload_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    previous_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    current_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: organization_invitations; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.organization_invitations (
    organization_invitation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    email character varying(255) NOT NULL,
    display_name character varying(255),
    membership_role character varying(255) NOT NULL,
    grant_platform_admin boolean DEFAULT false NOT NULL,
    status character varying(255) NOT NULL,
    token_digest character varying(255) NOT NULL,
    token_hint character varying(255) NOT NULL,
    expires_at timestamp without time zone NOT NULL,
    invited_by_user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    accepted_by_user_id character varying(255) COLLATE pg_catalog."C",
    accepted_at timestamp without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: organization_memberships; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.organization_memberships (
    organization_membership_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    role character varying(255) NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: organizations; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.organizations (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    slug character varying(255) NOT NULL COLLATE pg_catalog."C",
    display_name character varying(255) NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: platform_events; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.platform_events (
    platform_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    action character varying(255) NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    target_kind character varying(255),
    target_id character varying(255) COLLATE pg_catalog."C",
    target_label character varying(255),
    details jsonb DEFAULT '{}'::jsonb NOT NULL,
    occurred_at timestamp without time zone NOT NULL
);

--
-- Name: scoped_settings_revisions; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.scoped_settings_revisions (
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    scope_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    section_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    document jsonb NOT NULL,
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    actor_name character varying(255) NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT scoped_settings_positive_version CHECK ((version > 0))
);

--
-- Name: service_identities; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.service_identities (
    service_identity_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) COLLATE pg_catalog."C",
    display_name character varying(255) NOT NULL,
    capabilities character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    token_digest character varying(255) NOT NULL,
    token_hint character varying(255) NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: service_identity_accountables; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.service_identity_accountables (
    accountable_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    service_identity_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    event character varying(255) NOT NULL,
    actor_kind character varying(255) NOT NULL,
    user_id character varying(255) COLLATE pg_catalog."C",
    by_service_identity_id character varying(255) COLLATE pg_catalog."C",
    recorded_by_user_id character varying(255) COLLATE pg_catalog."C",
    recorded_at timestamp without time zone NOT NULL,
    CONSTRAINT service_identity_accountables_actor CHECK (((((actor_kind)::text = 'user'::text) AND (user_id IS NOT NULL) AND (by_service_identity_id IS NULL)) OR (((actor_kind)::text = 'service'::text) AND (by_service_identity_id IS NOT NULL) AND (user_id IS NULL)))),
    CONSTRAINT service_identity_accountables_event CHECK ((event IN ('issued', 'rotated', 'attributed')))
);

--
-- Name: user_local_credentials; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.user_local_credentials (
    local_credential_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    password_hash character varying(255) NOT NULL,
    password_salt character varying(255) NOT NULL,
    password_iterations integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: user_session_tokens; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.user_session_tokens (
    session_token_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    context character varying(255) NOT NULL,
    token_digest character varying(255) NOT NULL,
    token_hint character varying(255) NOT NULL,
    expires_at timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: users; Type: TABLE; Schema: platform; Owner: -
--

CREATE TABLE platform.users (
    user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    email character varying(255) NOT NULL,
    display_name character varying(255) NOT NULL,
    capabilities character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    confirmed_at timestamp without time zone
);

--
-- Name: account_events account_events_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.account_events
    ADD CONSTRAINT account_events_pkey PRIMARY KEY (account_event_id);

--
-- Name: background_jobs background_jobs_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.background_jobs
    ADD CONSTRAINT background_jobs_pkey PRIMARY KEY (job_id);

--
-- Name: job_outcome_resolutions job_outcome_resolutions_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.job_outcome_resolutions
    ADD CONSTRAINT job_outcome_resolutions_pkey PRIMARY KEY (item_id);

--
-- Name: missions missions_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.missions
    ADD CONSTRAINT missions_pkey PRIMARY KEY (mission_id);

--
-- Name: notifications notifications_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.notifications
    ADD CONSTRAINT notifications_pkey PRIMARY KEY (notification_id);

--
-- Name: operational_events operational_events_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.operational_events
    ADD CONSTRAINT operational_events_pkey PRIMARY KEY (event_id);

--
-- Name: organization_invitations organization_invitations_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.organization_invitations
    ADD CONSTRAINT organization_invitations_pkey PRIMARY KEY (organization_invitation_id);

--
-- Name: organization_memberships organization_memberships_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.organization_memberships
    ADD CONSTRAINT organization_memberships_pkey PRIMARY KEY (organization_membership_id);

--
-- Name: organizations organizations_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.organizations
    ADD CONSTRAINT organizations_pkey PRIMARY KEY (organization_id);

--
-- Name: platform_events platform_events_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.platform_events
    ADD CONSTRAINT platform_events_pkey PRIMARY KEY (platform_event_id);

--
-- Name: scoped_settings_revisions scoped_settings_revisions_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.scoped_settings_revisions
    ADD CONSTRAINT scoped_settings_revisions_pkey PRIMARY KEY (revision_id);

--
-- Name: service_identities service_identities_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.service_identities
    ADD CONSTRAINT service_identities_pkey PRIMARY KEY (service_identity_id);

--
-- Name: service_identity_accountables service_identity_accountables_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.service_identity_accountables
    ADD CONSTRAINT service_identity_accountables_pkey PRIMARY KEY (accountable_id);

--
-- Name: user_local_credentials user_local_credentials_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.user_local_credentials
    ADD CONSTRAINT user_local_credentials_pkey PRIMARY KEY (local_credential_id);

--
-- Name: user_session_tokens user_session_tokens_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.user_session_tokens
    ADD CONSTRAINT user_session_tokens_pkey PRIMARY KEY (session_token_id);

--
-- Name: users users_pkey; Type: CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (user_id);

--
-- Name: account_events_user_id_occurred_at_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX account_events_user_id_occurred_at_index ON platform.account_events USING btree (user_id, occurred_at);

--
-- Name: background_jobs_job_type_run_id_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX background_jobs_job_type_run_id_index ON platform.background_jobs USING btree (job_type, run_id);

--
-- Name: background_jobs_mission_id_inserted_at_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX background_jobs_mission_id_inserted_at_index ON platform.background_jobs USING btree (mission_id, inserted_at);

--
-- Name: background_jobs_queued_claim_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX background_jobs_queued_claim_idx ON platform.background_jobs USING btree (priority, inserted_at, job_id) WHERE ((status)::text = 'queued'::text);

--
-- Name: background_jobs_status_inserted_at_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX background_jobs_status_inserted_at_index ON platform.background_jobs USING btree (status, inserted_at);

--
-- Name: background_jobs_terminal_completed_at_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX background_jobs_terminal_completed_at_idx ON platform.background_jobs USING btree (completed_at, job_id) WHERE (status IN ('completed', 'failed'));

--
-- Name: job_outcome_resolutions_job_id_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX job_outcome_resolutions_job_id_index ON platform.job_outcome_resolutions USING btree (job_id);

--
-- Name: job_outcome_resolutions_mission_id_resolved_at_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX job_outcome_resolutions_mission_id_resolved_at_index ON platform.job_outcome_resolutions USING btree (mission_id, resolved_at);

--
-- Name: missions_org_mission_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX missions_org_mission_idx ON platform.missions USING btree (organization_id, mission_id);

--
-- Name: missions_org_slug_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX missions_org_slug_idx ON platform.missions USING btree (organization_id, slug);

--
-- Name: notifications_user_id_inserted_at_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX notifications_user_id_inserted_at_index ON platform.notifications USING btree (user_id, inserted_at);

--
-- Name: notifications_user_id_read_at_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX notifications_user_id_read_at_index ON platform.notifications USING btree (user_id, read_at);

--
-- Name: operational_events_category_time_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX operational_events_category_time_idx ON platform.operational_events USING btree (organization_id, mission_id, category, occurred_at);

--
-- Name: operational_events_kind_occurred_at_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX operational_events_kind_occurred_at_idx ON platform.operational_events USING btree (kind, occurred_at, event_id);

--
-- Name: operational_events_kind_time_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX operational_events_kind_time_idx ON platform.operational_events USING btree (organization_id, mission_id, kind, occurred_at);

--
-- Name: operational_events_replay_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX operational_events_replay_idx ON platform.operational_events USING btree (organization_id, mission_id, replay_run_id);

--
-- Name: operational_events_scope_time_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX operational_events_scope_time_idx ON platform.operational_events USING btree (organization_id, mission_id, occurred_at, event_id);

--
-- Name: operational_events_settled_subject_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX operational_events_settled_subject_idx ON platform.operational_events USING btree (organization_id, mission_id, subject_id, occurred_at, event_id) WHERE (((kind)::text = 'source_watermark_settled'::text) AND (replay_run_id IS NULL));

--
-- Name: operational_events_source_history_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX operational_events_source_history_idx ON platform.operational_events USING btree (organization_id, mission_id, source_record_kind, occurred_at, event_id, replay_run_id);

--
-- Name: operational_events_source_record_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX operational_events_source_record_idx ON platform.operational_events USING btree (mission_id, source_record_kind, source_record_id) WHERE ((source_record_kind IS NOT NULL) AND (source_record_id IS NOT NULL) AND (replay_run_id IS NULL));

--
-- Name: operational_events_source_record_replay_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX operational_events_source_record_replay_idx ON platform.operational_events USING btree (mission_id, source_record_kind, source_record_id, replay_run_id) WHERE ((source_record_kind IS NOT NULL) AND (source_record_id IS NOT NULL) AND (replay_run_id IS NOT NULL));

--
-- Name: operational_events_source_subject_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX operational_events_source_subject_idx ON platform.operational_events USING btree (organization_id, mission_id, subject_kind, subject_id, occurred_at DESC, event_id DESC) WHERE ((replay_run_id IS NULL) AND (kind IN ('operational_observable_metric_sampled', 'operational_observable_state_changed')));

--
-- Name: operational_events_subject_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX operational_events_subject_idx ON platform.operational_events USING btree (organization_id, mission_id, subject_kind, subject_id);

--
-- Name: organization_invitations_email_status_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX organization_invitations_email_status_index ON platform.organization_invitations USING btree (email, status);

--
-- Name: organization_invitations_expires_at_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX organization_invitations_expires_at_index ON platform.organization_invitations USING btree (expires_at);

--
-- Name: organization_invitations_organization_id_status_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX organization_invitations_organization_id_status_index ON platform.organization_invitations USING btree (organization_id, status);

--
-- Name: organization_invitations_token_digest_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX organization_invitations_token_digest_index ON platform.organization_invitations USING btree (token_digest);

--
-- Name: organization_memberships_organization_id_lifecycle_state_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX organization_memberships_organization_id_lifecycle_state_index ON platform.organization_memberships USING btree (organization_id, lifecycle_state);

--
-- Name: organization_memberships_user_id_lifecycle_state_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX organization_memberships_user_id_lifecycle_state_index ON platform.organization_memberships USING btree (user_id, lifecycle_state);

--
-- Name: organization_memberships_user_id_organization_id_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX organization_memberships_user_id_organization_id_index ON platform.organization_memberships USING btree (user_id, organization_id);

--
-- Name: organizations_slug_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX organizations_slug_idx ON platform.organizations USING btree (slug);

--
-- Name: platform_events_occurred_at_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX platform_events_occurred_at_index ON platform.platform_events USING btree (occurred_at);

--
-- Name: platform_events_organization_id_occurred_at_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX platform_events_organization_id_occurred_at_index ON platform.platform_events USING btree (organization_id, occurred_at);

--
-- Name: scoped_settings_revisions_version_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX scoped_settings_revisions_version_idx ON platform.scoped_settings_revisions USING btree (organization_id, scope_key, section_id, version);

--
-- Name: service_identities_token_digest_idx; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX service_identities_token_digest_idx ON platform.service_identities USING btree (token_digest);

--
-- Name: service_identity_accountables_organization_id_service_identity_; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX service_identity_accountables_organization_id_service_identity_ ON platform.service_identity_accountables USING btree (organization_id, service_identity_id);

--
-- Name: user_local_credentials_user_id_provider_key_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX user_local_credentials_user_id_provider_key_index ON platform.user_local_credentials USING btree (user_id, provider_key);

--
-- Name: user_session_tokens_expires_at_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX user_session_tokens_expires_at_index ON platform.user_session_tokens USING btree (expires_at);

--
-- Name: user_session_tokens_token_digest_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX user_session_tokens_token_digest_index ON platform.user_session_tokens USING btree (token_digest);

--
-- Name: user_session_tokens_user_id_context_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX user_session_tokens_user_id_context_index ON platform.user_session_tokens USING btree (user_id, context);

--
-- Name: users_confirmed_at_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE INDEX users_confirmed_at_index ON platform.users USING btree (confirmed_at);

--
-- Name: users_email_index; Type: INDEX; Schema: platform; Owner: -
--

CREATE UNIQUE INDEX users_email_index ON platform.users USING btree (email);

--
-- Name: missions missions_scope_immutable; Type: TRIGGER; Schema: platform; Owner: -
--

CREATE TRIGGER missions_scope_immutable BEFORE UPDATE OF mission_id, organization_id ON platform.missions FOR EACH ROW EXECUTE FUNCTION platform.cadence_mission_scope_immutable();

--
-- Name: service_identity_accountables service_identity_accountables_append_only_rows; Type: TRIGGER; Schema: platform; Owner: -
--

CREATE TRIGGER service_identity_accountables_append_only_rows BEFORE DELETE OR UPDATE ON platform.service_identity_accountables FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: service_identity_accountables service_identity_accountables_append_only_truncate; Type: TRIGGER; Schema: platform; Owner: -
--

CREATE TRIGGER service_identity_accountables_append_only_truncate BEFORE TRUNCATE ON platform.service_identity_accountables FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: background_jobs sync_organization_id_from_mission; Type: TRIGGER; Schema: platform; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON platform.background_jobs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: background_jobs background_jobs_org_mission_fk; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.background_jobs
    ADD CONSTRAINT background_jobs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: missions missions_organization_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.missions
    ADD CONSTRAINT missions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: notifications notifications_user_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.notifications
    ADD CONSTRAINT notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES platform.users(user_id) ON DELETE CASCADE;

--
-- Name: organization_invitations organization_invitations_accepted_by_user_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.organization_invitations
    ADD CONSTRAINT organization_invitations_accepted_by_user_id_fkey FOREIGN KEY (accepted_by_user_id) REFERENCES platform.users(user_id) ON DELETE SET NULL;

--
-- Name: organization_invitations organization_invitations_invited_by_user_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.organization_invitations
    ADD CONSTRAINT organization_invitations_invited_by_user_id_fkey FOREIGN KEY (invited_by_user_id) REFERENCES platform.users(user_id) ON DELETE SET NULL;

--
-- Name: organization_invitations organization_invitations_organization_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.organization_invitations
    ADD CONSTRAINT organization_invitations_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id) ON DELETE CASCADE;

--
-- Name: organization_memberships organization_memberships_organization_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.organization_memberships
    ADD CONSTRAINT organization_memberships_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id) ON DELETE CASCADE;

--
-- Name: organization_memberships organization_memberships_user_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.organization_memberships
    ADD CONSTRAINT organization_memberships_user_id_fkey FOREIGN KEY (user_id) REFERENCES platform.users(user_id) ON DELETE CASCADE;

--
-- Name: service_identities service_identities_mission_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.service_identities
    ADD CONSTRAINT service_identities_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: service_identities service_identities_org_mission_fk; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.service_identities
    ADD CONSTRAINT service_identities_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: service_identities service_identities_organization_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.service_identities
    ADD CONSTRAINT service_identities_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: service_identity_accountables service_identity_accountables_service_identity_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.service_identity_accountables
    ADD CONSTRAINT service_identity_accountables_service_identity_id_fkey FOREIGN KEY (service_identity_id) REFERENCES platform.service_identities(service_identity_id) ON DELETE RESTRICT;

--
-- Name: user_local_credentials user_local_credentials_user_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.user_local_credentials
    ADD CONSTRAINT user_local_credentials_user_id_fkey FOREIGN KEY (user_id) REFERENCES platform.users(user_id) ON DELETE CASCADE;

--
-- Name: user_session_tokens user_session_tokens_user_id_fkey; Type: FK CONSTRAINT; Schema: platform; Owner: -
--

ALTER TABLE ONLY platform.user_session_tokens
    ADD CONSTRAINT user_session_tokens_user_id_fkey FOREIGN KEY (user_id) REFERENCES platform.users(user_id) ON DELETE CASCADE;

--
-- PostgreSQL database dump complete
--


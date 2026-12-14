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
-- Name: data; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA data;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: active_limit_definitions; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.active_limit_definitions (
    definition_activation_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    limit_definition_lifecycle_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    limit_set_name character varying(255) NOT NULL,
    scope_type character varying(255),
    scope_ref character varying(255),
    realm character varying(255),
    event_type character varying(255) NOT NULL,
    limit_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    limit_definition_version integer NOT NULL,
    previous_limit_definition_id character varying(255) COLLATE pg_catalog."C",
    previous_limit_definition_version integer,
    active_from timestamp without time zone NOT NULL,
    active_to timestamp without time zone,
    reason character varying(255),
    last_seen_at timestamp without time zone NOT NULL,
    transition_count integer DEFAULT 1 NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: alarm_episode_events; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.alarm_episode_events (
    event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    episode_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    kind character varying(255) NOT NULL,
    actor jsonb,
    at timestamp without time zone NOT NULL,
    source_ref character varying(255),
    payload jsonb DEFAULT '{}'::jsonb NOT NULL
);

--
-- Name: alarm_episodes; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.alarm_episodes (
    episode_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    spacecraft_scope_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source character varying(255) NOT NULL,
    subject_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    parameter_ref character varying(255) NOT NULL,
    point_name character varying(255),
    context jsonb DEFAULT '{}'::jsonb NOT NULL,
    severity character varying(255) NOT NULL,
    peak_severity character varying(255) NOT NULL,
    source_state character varying(255) NOT NULL,
    state character varying(255) NOT NULL,
    opened_at timestamp without time zone NOT NULL,
    opened_by_ref character varying(255),
    first_value jsonb,
    last_value jsonb,
    last_observed_at timestamp without time zone NOT NULL,
    last_evaluated_at timestamp without time zone NOT NULL,
    cleared_at timestamp without time zone,
    cleared_by_ref character varying(255),
    cleared_unacknowledged boolean DEFAULT false NOT NULL,
    acknowledged_at timestamp without time zone,
    acknowledged_by jsonb,
    assignee jsonb,
    assigned_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: combined_downlink_records; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.combined_downlink_records (
    merged_record_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    realized_contact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    observation_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255),
    selected_path_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    selected_observation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    selected_reason character varying(255) NOT NULL,
    observed_at timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: data_source_health_events; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.data_source_health_events (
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
-- Name: data_source_health_statuses; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.data_source_health_statuses (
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
-- Name: data_source_watermark_events; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.data_source_watermark_events (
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
-- Name: data_source_watermark_statuses; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.data_source_watermark_statuses (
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
-- Name: derived_telemetry_evaluation_runs; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.derived_telemetry_evaluation_runs (
    derived_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    evaluated_sample_count integer DEFAULT 0 NOT NULL,
    emitted_sample_count integer DEFAULT 0 NOT NULL,
    definition_count integer DEFAULT 0 NOT NULL,
    failure_reason jsonb,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: derived_telemetry_latest_value_rebuild_runs; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.derived_telemetry_latest_value_rebuild_runs (
    rebuild_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    rebuilt_value_count integer DEFAULT 0 NOT NULL,
    failure_reason jsonb,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: derived_telemetry_latest_values; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.derived_telemetry_latest_values (
    id bigint NOT NULL,
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_scope_id character varying(255) DEFAULT ''::character varying NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_name character varying(255) NOT NULL,
    derived_sample_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    derived_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    derived_definition_version integer NOT NULL,
    trigger_sample_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    value jsonb NOT NULL,
    quality_state character varying(255) NOT NULL,
    generation_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    provenance jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: derived_telemetry_latest_values_id_seq; Type: SEQUENCE; Schema: data; Owner: -
--

CREATE SEQUENCE data.derived_telemetry_latest_values_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: derived_telemetry_latest_values_id_seq; Type: SEQUENCE OWNED BY; Schema: data; Owner: -
--

ALTER SEQUENCE data.derived_telemetry_latest_values_id_seq OWNED BY data.derived_telemetry_latest_values.id;

--
-- Name: derived_telemetry_samples; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.derived_telemetry_samples (
    derived_sample_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_name character varying(255) NOT NULL,
    derived_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    derived_definition_version integer NOT NULL,
    trigger_sample_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    value jsonb NOT NULL,
    quality_state character varying(255) NOT NULL,
    generation_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    provenance jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: downlink_diagnostics; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.downlink_diagnostics (
    diagnostic_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    realized_contact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    observation_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    path_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    selected_path_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    observation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    competing_observation_id character varying(255) COLLATE pg_catalog."C",
    diagnostic_kind character varying(255) NOT NULL,
    recorded_at timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: downlink_observations; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.downlink_observations (
    observation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    realized_contact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    path_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255),
    observation_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    quality_score integer DEFAULT 0 NOT NULL,
    observed_at timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: governed_limit_definitions; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.governed_limit_definitions (
    id bigint NOT NULL,
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    limit_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    limit_set_name character varying(255) NOT NULL,
    thresholds jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: governed_limit_definitions_id_seq; Type: SEQUENCE; Schema: data; Owner: -
--

CREATE SEQUENCE data.governed_limit_definitions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_limit_definitions_id_seq; Type: SEQUENCE OWNED BY; Schema: data; Owner: -
--

ALTER SEQUENCE data.governed_limit_definitions_id_seq OWNED BY data.governed_limit_definitions.id;

--
-- Name: ingress_archive_evidence_entries; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.ingress_archive_evidence_entries (
    evidence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    segment_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    object_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    archive_backend character varying(255) NOT NULL,
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255),
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    protocol_family character varying(255) NOT NULL,
    direction character varying(255) NOT NULL,
    source_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    source_ref character varying(255),
    realized_contact_id character varying(255) COLLATE pg_catalog."C",
    path_id character varying(255) COLLATE pg_catalog."C",
    provider_binding_id character varying(255) COLLATE pg_catalog."C",
    raw_size_bytes integer NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    content_sha256 bytea
);

--
-- Name: ingress_raw_evidence; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.ingress_raw_evidence (
    evidence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    protocol_family character varying(255) NOT NULL,
    direction character varying(255) NOT NULL,
    raw bytea NOT NULL,
    source_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    source_ref character varying(255),
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    source_endpoint_ref character varying(255),
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: limit_definition_lifecycle_events; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.limit_definition_lifecycle_events (
    limit_definition_lifecycle_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    definition_activation_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    limit_set_name character varying(255) NOT NULL,
    scope_type character varying(255),
    scope_ref character varying(255),
    realm character varying(255),
    event_type character varying(255) NOT NULL,
    limit_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    limit_definition_version integer NOT NULL,
    previous_limit_definition_id character varying(255) COLLATE pg_catalog."C",
    previous_limit_definition_version integer,
    active_from timestamp without time zone NOT NULL,
    active_to timestamp without time zone,
    reason character varying(255),
    observed_at timestamp without time zone NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: managed_action_requests; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.managed_action_requests (
    action_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    capability_instance_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    partition_affinity character varying(255) NOT NULL,
    partition_value character varying(255) NOT NULL,
    action_kind character varying(255) NOT NULL,
    packet_id character varying(255) COLLATE pg_catalog."C",
    evidence_id character varying(255) COLLATE pg_catalog."C",
    request_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    requested_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: managed_capability_records; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.managed_capability_records (
    capability_record_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    capability_instance_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    partition_affinity character varying(255) NOT NULL,
    partition_value character varying(255) NOT NULL,
    event_kind character varying(255) NOT NULL,
    packet_id character varying(255) COLLATE pg_catalog."C",
    evidence_id character varying(255) COLLATE pg_catalog."C",
    timer_key character varying(255) COLLATE pg_catalog."C",
    emitted_record_kinds jsonb DEFAULT '{}'::jsonb NOT NULL,
    emitted_record_count integer NOT NULL,
    action_request_count integer NOT NULL,
    state_snapshot jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    recorded_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: managed_timer_events; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.managed_timer_events (
    timer_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    capability_instance_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    partition_affinity character varying(255) NOT NULL,
    partition_value character varying(255) NOT NULL,
    timer_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    event_kind character varying(255) NOT NULL,
    packet_id character varying(255) COLLATE pg_catalog."C",
    evidence_id character varying(255) COLLATE pg_catalog."C",
    due_at timestamp without time zone,
    occurred_at timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: partition_stream_keys; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.partition_stream_keys (
    ordinal bigint NOT NULL,
    mission_id text NOT NULL COLLATE pg_catalog."C",
    partition_id text NOT NULL COLLATE pg_catalog."C",
    stream_key text NOT NULL COLLATE pg_catalog."C",
    inserted_at timestamp without time zone DEFAULT now() NOT NULL
);

--
-- Name: partition_stream_keys_ordinal_seq; Type: SEQUENCE; Schema: data; Owner: -
--

CREATE SEQUENCE data.partition_stream_keys_ordinal_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: partition_stream_keys_ordinal_seq; Type: SEQUENCE OWNED BY; Schema: data; Owner: -
--

ALTER SEQUENCE data.partition_stream_keys_ordinal_seq OWNED BY data.partition_stream_keys.ordinal;

--
-- Name: protocol_anomalies; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.protocol_anomalies (
    anomaly_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    evidence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255),
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    protocol_family character varying(255) NOT NULL,
    direction character varying(255) NOT NULL,
    anomaly_kind character varying(255) NOT NULL,
    scid integer,
    vcid integer,
    map_id integer,
    frame_seq integer,
    raw_frame_offset_bytes integer,
    raw_frame_length_bytes integer,
    recorded_at timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: protocol_archive_quarantine; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.protocol_archive_quarantine (
    quarantine_entry_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    organization_id text COLLATE pg_catalog."C",
    realized_contact_id text COLLATE pg_catalog."C",
    spacecraft_id text COLLATE pg_catalog."C",
    record_kind text NOT NULL,
    record_id text NOT NULL COLLATE pg_catalog."C",
    error_code text NOT NULL,
    error text,
    entry bytea NOT NULL,
    receipt_time timestamp without time zone,
    first_seen_at timestamp without time zone NOT NULL,
    last_seen_at timestamp without time zone NOT NULL,
    last_retry jsonb,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: protocol_archive_quarantine_resolutions; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.protocol_archive_quarantine_resolutions (
    resolution_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    item_id text NOT NULL COLLATE pg_catalog."C",
    realized_contact_id text COLLATE pg_catalog."C",
    spacecraft_id text COLLATE pg_catalog."C",
    error_code text NOT NULL,
    action text NOT NULL,
    actor jsonb NOT NULL,
    note text,
    counts jsonb NOT NULL,
    resolved_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: protocol_archive_record_identities; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.protocol_archive_record_identities (
    record_kind character varying(255) NOT NULL,
    record_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    content_sha256 bytea NOT NULL,
    segment_id bigint NOT NULL
);

--
-- Name: protocol_archive_segments; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.protocol_archive_segments (
    id bigint NOT NULL,
    archive_backend character varying(255) NOT NULL,
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    object_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_count integer NOT NULL,
    frame_count integer NOT NULL,
    first_receipt_time timestamp without time zone NOT NULL,
    last_receipt_time timestamp without time zone NOT NULL,
    spacecraft_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    realized_contact_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    source_refs character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    evidence_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    frames_by_contact jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: protocol_archive_segments_id_seq; Type: SEQUENCE; Schema: data; Owner: -
--

CREATE SEQUENCE data.protocol_archive_segments_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: protocol_archive_segments_id_seq; Type: SEQUENCE OWNED BY; Schema: data; Owner: -
--

ALTER SEQUENCE data.protocol_archive_segments_id_seq OWNED BY data.protocol_archive_segments.id;

--
-- Name: protocol_packet_records; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.protocol_packet_records (
    packet_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    evidence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    protocol_family character varying(255) NOT NULL,
    packet_kind character varying(255) NOT NULL,
    apid integer NOT NULL,
    sequence_flags integer NOT NULL,
    sequence_count integer NOT NULL,
    secondary_header boolean NOT NULL,
    packet_data bytea NOT NULL,
    source_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    provenance jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    source_endpoint_ref character varying(255),
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: protocol_transfer_frame_records; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.protocol_transfer_frame_records (
    frame_record_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    evidence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255),
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    protocol_family character varying(255) NOT NULL,
    direction character varying(255) NOT NULL,
    scid integer NOT NULL,
    vcid integer NOT NULL,
    map_id integer,
    frame_seq integer NOT NULL,
    raw_frame_offset_bytes integer NOT NULL,
    raw_frame_length_bytes integer NOT NULL,
    payload_length_bytes integer NOT NULL,
    first_header_pointer integer,
    quality character varying(255),
    source_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: replay_dispatch_decisions; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.replay_dispatch_decisions (
    dispatch_decision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    replay_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    evidence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    status character varying(255) NOT NULL,
    matched_rule_ids jsonb DEFAULT '{"items": []}'::jsonb NOT NULL,
    anomalies jsonb DEFAULT '{"items": []}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: replay_dispatch_work_items; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.replay_dispatch_work_items (
    id bigint NOT NULL,
    dispatch_decision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_rule_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    handler_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: replay_dispatch_work_items_id_seq; Type: SEQUENCE; Schema: data; Owner: -
--

CREATE SEQUENCE data.replay_dispatch_work_items_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: replay_dispatch_work_items_id_seq; Type: SEQUENCE OWNED BY; Schema: data; Owner: -
--

ALTER SEQUENCE data.replay_dispatch_work_items_id_seq OWNED BY data.replay_dispatch_work_items.id;

--
-- Name: replay_managed_action_requests; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.replay_managed_action_requests (
    action_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    replay_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    capability_instance_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    partition_affinity character varying(255) NOT NULL,
    partition_value character varying(255) NOT NULL,
    action_kind character varying(255) NOT NULL,
    packet_id character varying(255) COLLATE pg_catalog."C",
    evidence_id character varying(255) COLLATE pg_catalog."C",
    request_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    requested_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: replay_managed_capability_records; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.replay_managed_capability_records (
    capability_record_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    replay_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    capability_instance_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    partition_affinity character varying(255) NOT NULL,
    partition_value character varying(255) NOT NULL,
    event_kind character varying(255) NOT NULL,
    packet_id character varying(255) COLLATE pg_catalog."C",
    evidence_id character varying(255) COLLATE pg_catalog."C",
    timer_key character varying(255) COLLATE pg_catalog."C",
    emitted_record_kinds jsonb DEFAULT '{"items": []}'::jsonb NOT NULL,
    emitted_record_count integer NOT NULL,
    action_request_count integer NOT NULL,
    state_snapshot jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    recorded_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: replay_managed_timer_events; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.replay_managed_timer_events (
    timer_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    replay_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    capability_instance_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    partition_affinity character varying(255) NOT NULL,
    partition_value character varying(255) NOT NULL,
    timer_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    event_kind character varying(255) NOT NULL,
    packet_id character varying(255) COLLATE pg_catalog."C",
    evidence_id character varying(255) COLLATE pg_catalog."C",
    due_at timestamp without time zone,
    occurred_at timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: replay_runs; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.replay_runs (
    replay_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    status character varying(255) NOT NULL,
    replayed_evidence_count integer DEFAULT 0 NOT NULL,
    replayed_packet_count integer DEFAULT 0 NOT NULL,
    replayed_sample_count integer DEFAULT 0 NOT NULL,
    failure_reason jsonb,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: replay_telemetry_samples; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.replay_telemetry_samples (
    sample_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    replay_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    evidence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_name character varying(255) NOT NULL,
    packet_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_definition_version integer NOT NULL,
    raw_value jsonb NOT NULL,
    engineering_value jsonb NOT NULL,
    quality_state character varying(255) NOT NULL,
    generation_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    provenance jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: semantic_alarm_acknowledgements; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.semantic_alarm_acknowledgements (
    acknowledgement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    transition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    actor jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    note text,
    acknowledged_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: semantic_alarm_transitions; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.semantic_alarm_transitions (
    transition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    evaluation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    parameter_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    from_state character varying(255) NOT NULL,
    to_state character varying(255) NOT NULL,
    receipt_time timestamp without time zone NOT NULL,
    transition_document jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: semantic_fleet_alarm_summaries; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.semantic_fleet_alarm_summaries (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    worst_rank smallint NOT NULL,
    active integer NOT NULL,
    last_received_at timestamp without time zone NOT NULL,
    worst_state_id bigint NOT NULL
);

--
-- Name: semantic_latest_alarm_states; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.semantic_latest_alarm_states (
    id bigint NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_scope_id character varying(255) DEFAULT ''::character varying NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    parameter_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    evaluation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    transition_id character varying(255) COLLATE pg_catalog."C",
    effective_state character varying(255) NOT NULL,
    receipt_time timestamp without time zone NOT NULL,
    state_document jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    generation_time timestamp without time zone
);

--
-- Name: semantic_latest_alarm_states_id_seq; Type: SEQUENCE; Schema: data; Owner: -
--

CREATE SEQUENCE data.semantic_latest_alarm_states_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: semantic_latest_alarm_states_id_seq; Type: SEQUENCE OWNED BY; Schema: data; Owner: -
--

ALTER SEQUENCE data.semantic_latest_alarm_states_id_seq OWNED BY data.semantic_latest_alarm_states.id;

--
-- Name: semantic_live_policies; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.semantic_live_policies (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    generation integer NOT NULL,
    policy_ids text[] DEFAULT ARRAY[]::text[] NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    groups jsonb DEFAULT '[]'::jsonb NOT NULL,
    CONSTRAINT semantic_live_policies_positive CHECK ((generation > 0))
);

--
-- Name: semantic_monitoring_evaluations; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.semantic_monitoring_evaluations (
    evaluation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    parameter_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    update_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_model_revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    runtime_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    evaluated_state character varying(255) NOT NULL,
    effective_state character varying(255) NOT NULL,
    previous_state character varying(255),
    transitioned boolean DEFAULT false NOT NULL,
    matched_context character varying(255),
    violation_count integer DEFAULT 0 NOT NULL,
    conformance_count integer DEFAULT 0 NOT NULL,
    generation_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    evaluation_document jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: semantic_runtime_heads; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.semantic_runtime_heads (
    organization_scope_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    partition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    runtime_basis_sha256 character varying(255) NOT NULL,
    generation bigint NOT NULL,
    ownership_epoch bigint DEFAULT 0 NOT NULL
);

--
-- Name: semantic_runtime_snapshots; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.semantic_runtime_snapshots (
    organization_scope_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    partition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    runtime_basis_sha256 character varying(255) NOT NULL,
    version integer NOT NULL,
    ownership_epoch bigint NOT NULL,
    state_term bytea NOT NULL,
    resume jsonb DEFAULT '{}'::jsonb NOT NULL,
    integrity_sha256 character varying(255) NOT NULL,
    snapshotted_at timestamp without time zone NOT NULL
);

--
-- Name: telemetry_fleet_limit_summaries; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.telemetry_fleet_limit_summaries (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    worst_rank smallint NOT NULL,
    violating integer NOT NULL,
    last_received_at timestamp without time zone,
    worst_state_id bigint
);

--
-- Name: telemetry_latest_limit_state_rebuild_runs; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.telemetry_latest_limit_state_rebuild_runs (
    rebuild_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    rebuilt_state_count integer DEFAULT 0 NOT NULL,
    failure_reason jsonb,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: telemetry_latest_limit_states; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.telemetry_latest_limit_states (
    id bigint NOT NULL,
    limit_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_scope_id character varying(255) DEFAULT ''::character varying NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_name character varying(255) NOT NULL,
    source_sample_type character varying(255) NOT NULL,
    sample_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    limit_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    limit_definition_version integer NOT NULL,
    limit_set_name character varying(255) NOT NULL,
    evaluated_value jsonb NOT NULL,
    limit_state character varying(255) NOT NULL,
    normalized_state character varying(255) NOT NULL,
    violation boolean NOT NULL,
    generation_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    provenance jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: telemetry_latest_limit_states_id_seq; Type: SEQUENCE; Schema: data; Owner: -
--

CREATE SEQUENCE data.telemetry_latest_limit_states_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: telemetry_latest_limit_states_id_seq; Type: SEQUENCE OWNED BY; Schema: data; Owner: -
--

ALTER SEQUENCE data.telemetry_latest_limit_states_id_seq OWNED BY data.telemetry_latest_limit_states.id;

--
-- Name: telemetry_latest_value_rebuild_runs; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.telemetry_latest_value_rebuild_runs (
    rebuild_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    rebuilt_value_count integer DEFAULT 0 NOT NULL,
    failure_reason jsonb,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: telemetry_latest_values; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.telemetry_latest_values (
    id bigint NOT NULL,
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_scope_id character varying(255) DEFAULT ''::character varying NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_name character varying(255) NOT NULL,
    sample_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    evidence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_definition_version integer NOT NULL,
    raw_value jsonb NOT NULL,
    engineering_value jsonb NOT NULL,
    quality_state character varying(255) NOT NULL,
    generation_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    provenance jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    realm character varying(255) DEFAULT ''::character varying NOT NULL,
    data_source_id character varying(255) DEFAULT ''::character varying NOT NULL COLLATE pg_catalog."C",
    binding_id character varying(255) DEFAULT ''::character varying NOT NULL COLLATE pg_catalog."C"
);

--
-- Name: telemetry_latest_values_id_seq; Type: SEQUENCE; Schema: data; Owner: -
--

CREATE SEQUENCE data.telemetry_latest_values_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: telemetry_latest_values_id_seq; Type: SEQUENCE OWNED BY; Schema: data; Owner: -
--

ALTER SEQUENCE data.telemetry_latest_values_id_seq OWNED BY data.telemetry_latest_values.id;

--
-- Name: telemetry_limit_evaluation_runs; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.telemetry_limit_evaluation_runs (
    limit_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    evaluated_sample_count integer DEFAULT 0 NOT NULL,
    emitted_event_count integer DEFAULT 0 NOT NULL,
    definition_count integer DEFAULT 0 NOT NULL,
    failure_reason jsonb,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: telemetry_limit_events; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.telemetry_limit_events (
    limit_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_name character varying(255) NOT NULL,
    source_sample_type character varying(255) NOT NULL,
    sample_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    limit_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    limit_definition_version integer NOT NULL,
    limit_set_name character varying(255) NOT NULL,
    evaluated_value jsonb NOT NULL,
    limit_state character varying(255) NOT NULL,
    normalized_state character varying(255) NOT NULL,
    violation boolean NOT NULL,
    generation_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    provenance jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: telemetry_observation_identity_decision_events; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.telemetry_observation_identity_decision_events (
    decision_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    observation_identity_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    realm character varying(255) NOT NULL,
    replay_run_id character varying(255) COLLATE pg_catalog."C",
    data_source_id character varying(255) COLLATE pg_catalog."C",
    binding_id character varying(255) COLLATE pg_catalog."C",
    observable_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    decision character varying(255) NOT NULL,
    decision_reason character varying(255) NOT NULL,
    actor_id character varying(255) COLLATE pg_catalog."C",
    actor_kind character varying(255),
    evidence_ref jsonb DEFAULT '{}'::jsonb NOT NULL,
    previous_state jsonb NOT NULL,
    new_state jsonb NOT NULL,
    occurred_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: telemetry_observation_identity_states; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.telemetry_observation_identity_states (
    observation_identity_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    realm character varying(255) NOT NULL,
    replay_run_id character varying(255) COLLATE pg_catalog."C",
    data_source_id character varying(255) COLLATE pg_catalog."C",
    binding_id character varying(255) COLLATE pg_catalog."C",
    observable_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    canonical_observation_id character varying(255) COLLATE pg_catalog."C",
    canonical_sample_id character varying(255) COLLATE pg_catalog."C",
    canonical_revision integer,
    latest_observation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    latest_sample_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    latest_revision integer NOT NULL,
    validity_state character varying(255) NOT NULL,
    canonical_count integer DEFAULT 0 NOT NULL,
    duplicate_count integer DEFAULT 0 NOT NULL,
    conflict_count integer DEFAULT 0 NOT NULL,
    superseded_count integer DEFAULT 0 NOT NULL,
    advisory_count integer DEFAULT 0 NOT NULL,
    first_seen_at timestamp without time zone NOT NULL,
    last_seen_at timestamp without time zone NOT NULL,
    decided_at timestamp without time zone,
    decision_reason character varying(255),
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    decision_event_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: telemetry_samples; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.telemetry_samples (
    sample_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    evidence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_name character varying(255) NOT NULL,
    packet_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_definition_version integer NOT NULL,
    raw_value jsonb NOT NULL,
    engineering_value jsonb NOT NULL,
    quality_state character varying(255) NOT NULL,
    generation_time timestamp without time zone,
    receipt_time timestamp without time zone NOT NULL,
    provenance jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: transport_action_requests; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.transport_action_requests (
    action_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    realized_contact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    path_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    capability_instance_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    partition_affinity character varying(255) NOT NULL,
    partition_value character varying(255) NOT NULL,
    action_kind character varying(255) NOT NULL,
    request_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    requested_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    command_release_attempt_id character varying(255) COLLATE pg_catalog."C",
    command_request_id character varying(255) COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255),
    command_name character varying(255),
    signal_phase character varying(255),
    reconciliation_evidence jsonb DEFAULT '{}'::jsonb NOT NULL
);

--
-- Name: transport_capability_records; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.transport_capability_records (
    transport_record_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    realized_contact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    path_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    capability_instance_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    partition_affinity character varying(255) NOT NULL,
    partition_value character varying(255) NOT NULL,
    event_kind character varying(255) NOT NULL,
    timer_key character varying(255) COLLATE pg_catalog."C",
    emitted_record_kinds jsonb DEFAULT '{}'::jsonb NOT NULL,
    emitted_record_count integer NOT NULL,
    action_request_count integer NOT NULL,
    state_snapshot jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    recorded_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: transport_timer_events; Type: TABLE; Schema: data; Owner: -
--

CREATE TABLE data.transport_timer_events (
    timer_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    realized_contact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    path_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    capability_instance_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    partition_affinity character varying(255) NOT NULL,
    partition_value character varying(255) NOT NULL,
    timer_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    event_kind character varying(255) NOT NULL,
    due_at timestamp without time zone,
    occurred_at timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: derived_telemetry_latest_values id; Type: DEFAULT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.derived_telemetry_latest_values ALTER COLUMN id SET DEFAULT nextval('data.derived_telemetry_latest_values_id_seq'::regclass);

--
-- Name: governed_limit_definitions id; Type: DEFAULT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.governed_limit_definitions ALTER COLUMN id SET DEFAULT nextval('data.governed_limit_definitions_id_seq'::regclass);

--
-- Name: partition_stream_keys ordinal; Type: DEFAULT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.partition_stream_keys ALTER COLUMN ordinal SET DEFAULT nextval('data.partition_stream_keys_ordinal_seq'::regclass);

--
-- Name: protocol_archive_segments id; Type: DEFAULT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_archive_segments ALTER COLUMN id SET DEFAULT nextval('data.protocol_archive_segments_id_seq'::regclass);

--
-- Name: replay_dispatch_work_items id; Type: DEFAULT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_dispatch_work_items ALTER COLUMN id SET DEFAULT nextval('data.replay_dispatch_work_items_id_seq'::regclass);

--
-- Name: semantic_latest_alarm_states id; Type: DEFAULT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_latest_alarm_states ALTER COLUMN id SET DEFAULT nextval('data.semantic_latest_alarm_states_id_seq'::regclass);

--
-- Name: telemetry_latest_limit_states id; Type: DEFAULT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_limit_states ALTER COLUMN id SET DEFAULT nextval('data.telemetry_latest_limit_states_id_seq'::regclass);

--
-- Name: telemetry_latest_values id; Type: DEFAULT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_values ALTER COLUMN id SET DEFAULT nextval('data.telemetry_latest_values_id_seq'::regclass);

--
-- Name: active_limit_definitions active_limit_definitions_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.active_limit_definitions
    ADD CONSTRAINT active_limit_definitions_pkey PRIMARY KEY (definition_activation_key);

--
-- Name: alarm_episode_events alarm_episode_events_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.alarm_episode_events
    ADD CONSTRAINT alarm_episode_events_pkey PRIMARY KEY (event_id);

--
-- Name: alarm_episodes alarm_episodes_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.alarm_episodes
    ADD CONSTRAINT alarm_episodes_pkey PRIMARY KEY (episode_id);

--
-- Name: combined_downlink_records combined_downlink_records_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.combined_downlink_records
    ADD CONSTRAINT combined_downlink_records_pkey PRIMARY KEY (merged_record_id);

--
-- Name: data_source_health_events data_source_health_events_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.data_source_health_events
    ADD CONSTRAINT data_source_health_events_pkey PRIMARY KEY (source_health_event_id);

--
-- Name: data_source_health_statuses data_source_health_statuses_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.data_source_health_statuses
    ADD CONSTRAINT data_source_health_statuses_pkey PRIMARY KEY (source_health_key);

--
-- Name: data_source_watermark_events data_source_watermark_events_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.data_source_watermark_events
    ADD CONSTRAINT data_source_watermark_events_pkey PRIMARY KEY (source_watermark_event_id);

--
-- Name: data_source_watermark_statuses data_source_watermark_statuses_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.data_source_watermark_statuses
    ADD CONSTRAINT data_source_watermark_statuses_pkey PRIMARY KEY (source_watermark_key);

--
-- Name: derived_telemetry_evaluation_runs derived_telemetry_evaluation_runs_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.derived_telemetry_evaluation_runs
    ADD CONSTRAINT derived_telemetry_evaluation_runs_pkey PRIMARY KEY (derived_run_id);

--
-- Name: derived_telemetry_latest_value_rebuild_runs derived_telemetry_latest_value_rebuild_runs_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.derived_telemetry_latest_value_rebuild_runs
    ADD CONSTRAINT derived_telemetry_latest_value_rebuild_runs_pkey PRIMARY KEY (rebuild_run_id);

--
-- Name: derived_telemetry_latest_values derived_telemetry_latest_values_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.derived_telemetry_latest_values
    ADD CONSTRAINT derived_telemetry_latest_values_pkey PRIMARY KEY (id);

--
-- Name: derived_telemetry_samples derived_telemetry_samples_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.derived_telemetry_samples
    ADD CONSTRAINT derived_telemetry_samples_pkey PRIMARY KEY (derived_sample_id);

--
-- Name: downlink_diagnostics downlink_diagnostics_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.downlink_diagnostics
    ADD CONSTRAINT downlink_diagnostics_pkey PRIMARY KEY (diagnostic_id);

--
-- Name: downlink_observations downlink_observations_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.downlink_observations
    ADD CONSTRAINT downlink_observations_pkey PRIMARY KEY (observation_id);

--
-- Name: governed_limit_definitions governed_limit_definitions_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.governed_limit_definitions
    ADD CONSTRAINT governed_limit_definitions_pkey PRIMARY KEY (id);

--
-- Name: ingress_archive_evidence_entries ingress_archive_evidence_entries_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.ingress_archive_evidence_entries
    ADD CONSTRAINT ingress_archive_evidence_entries_pkey PRIMARY KEY (evidence_id);

--
-- Name: ingress_raw_evidence ingress_raw_evidence_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.ingress_raw_evidence
    ADD CONSTRAINT ingress_raw_evidence_pkey PRIMARY KEY (evidence_id);

--
-- Name: limit_definition_lifecycle_events limit_definition_lifecycle_events_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.limit_definition_lifecycle_events
    ADD CONSTRAINT limit_definition_lifecycle_events_pkey PRIMARY KEY (limit_definition_lifecycle_event_id);

--
-- Name: managed_action_requests managed_action_requests_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.managed_action_requests
    ADD CONSTRAINT managed_action_requests_pkey PRIMARY KEY (action_request_id);

--
-- Name: managed_capability_records managed_capability_records_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.managed_capability_records
    ADD CONSTRAINT managed_capability_records_pkey PRIMARY KEY (capability_record_id);

--
-- Name: managed_timer_events managed_timer_events_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.managed_timer_events
    ADD CONSTRAINT managed_timer_events_pkey PRIMARY KEY (timer_event_id);

--
-- Name: partition_stream_keys partition_stream_keys_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.partition_stream_keys
    ADD CONSTRAINT partition_stream_keys_pkey PRIMARY KEY (ordinal);

--
-- Name: protocol_anomalies protocol_anomalies_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_anomalies
    ADD CONSTRAINT protocol_anomalies_pkey PRIMARY KEY (anomaly_id);

--
-- Name: protocol_archive_quarantine protocol_archive_quarantine_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_archive_quarantine
    ADD CONSTRAINT protocol_archive_quarantine_pkey PRIMARY KEY (quarantine_entry_id);

--
-- Name: protocol_archive_quarantine_resolutions protocol_archive_quarantine_resolutions_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_archive_quarantine_resolutions
    ADD CONSTRAINT protocol_archive_quarantine_resolutions_pkey PRIMARY KEY (resolution_id);

--
-- Name: protocol_archive_record_identities protocol_archive_record_identities_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_archive_record_identities
    ADD CONSTRAINT protocol_archive_record_identities_pkey PRIMARY KEY (record_kind, record_id);

--
-- Name: protocol_archive_segments protocol_archive_segments_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_archive_segments
    ADD CONSTRAINT protocol_archive_segments_pkey PRIMARY KEY (id);

--
-- Name: protocol_packet_records protocol_packet_records_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_packet_records
    ADD CONSTRAINT protocol_packet_records_pkey PRIMARY KEY (packet_id);

--
-- Name: protocol_transfer_frame_records protocol_transfer_frame_records_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_transfer_frame_records
    ADD CONSTRAINT protocol_transfer_frame_records_pkey PRIMARY KEY (frame_record_id);

--
-- Name: replay_dispatch_decisions replay_dispatch_decisions_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_dispatch_decisions
    ADD CONSTRAINT replay_dispatch_decisions_pkey PRIMARY KEY (dispatch_decision_id);

--
-- Name: replay_dispatch_work_items replay_dispatch_work_items_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_dispatch_work_items
    ADD CONSTRAINT replay_dispatch_work_items_pkey PRIMARY KEY (id);

--
-- Name: replay_managed_action_requests replay_managed_action_requests_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_action_requests
    ADD CONSTRAINT replay_managed_action_requests_pkey PRIMARY KEY (action_request_id);

--
-- Name: replay_managed_capability_records replay_managed_capability_records_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_capability_records
    ADD CONSTRAINT replay_managed_capability_records_pkey PRIMARY KEY (capability_record_id);

--
-- Name: replay_managed_timer_events replay_managed_timer_events_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_timer_events
    ADD CONSTRAINT replay_managed_timer_events_pkey PRIMARY KEY (timer_event_id);

--
-- Name: replay_runs replay_runs_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_runs
    ADD CONSTRAINT replay_runs_pkey PRIMARY KEY (replay_run_id);

--
-- Name: replay_telemetry_samples replay_telemetry_samples_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_telemetry_samples
    ADD CONSTRAINT replay_telemetry_samples_pkey PRIMARY KEY (sample_id);

--
-- Name: semantic_alarm_acknowledgements semantic_alarm_acknowledgements_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_alarm_acknowledgements
    ADD CONSTRAINT semantic_alarm_acknowledgements_pkey PRIMARY KEY (acknowledgement_id);

--
-- Name: semantic_alarm_transitions semantic_alarm_transitions_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_alarm_transitions
    ADD CONSTRAINT semantic_alarm_transitions_pkey PRIMARY KEY (transition_id);

--
-- Name: semantic_fleet_alarm_summaries semantic_fleet_alarm_summaries_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_fleet_alarm_summaries
    ADD CONSTRAINT semantic_fleet_alarm_summaries_pkey PRIMARY KEY (organization_id, mission_id, spacecraft_id);

--
-- Name: semantic_latest_alarm_states semantic_latest_alarm_states_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_latest_alarm_states
    ADD CONSTRAINT semantic_latest_alarm_states_pkey PRIMARY KEY (id);

--
-- Name: semantic_live_policies semantic_live_policies_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_live_policies
    ADD CONSTRAINT semantic_live_policies_pkey PRIMARY KEY (organization_id, mission_id);

--
-- Name: semantic_monitoring_evaluations semantic_monitoring_evaluations_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_monitoring_evaluations
    ADD CONSTRAINT semantic_monitoring_evaluations_pkey PRIMARY KEY (evaluation_id);

--
-- Name: semantic_runtime_heads semantic_runtime_heads_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_runtime_heads
    ADD CONSTRAINT semantic_runtime_heads_pkey PRIMARY KEY (organization_scope_id, mission_id, partition_id);

--
-- Name: semantic_runtime_snapshots semantic_runtime_snapshots_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_runtime_snapshots
    ADD CONSTRAINT semantic_runtime_snapshots_pkey PRIMARY KEY (organization_scope_id, mission_id, partition_id);

--
-- Name: telemetry_fleet_limit_summaries telemetry_fleet_limit_summaries_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_fleet_limit_summaries
    ADD CONSTRAINT telemetry_fleet_limit_summaries_pkey PRIMARY KEY (organization_id, mission_id, spacecraft_id);

--
-- Name: telemetry_latest_limit_state_rebuild_runs telemetry_latest_limit_state_rebuild_runs_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_limit_state_rebuild_runs
    ADD CONSTRAINT telemetry_latest_limit_state_rebuild_runs_pkey PRIMARY KEY (rebuild_run_id);

--
-- Name: telemetry_latest_limit_states telemetry_latest_limit_states_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_limit_states
    ADD CONSTRAINT telemetry_latest_limit_states_pkey PRIMARY KEY (id);

--
-- Name: telemetry_latest_value_rebuild_runs telemetry_latest_value_rebuild_runs_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_value_rebuild_runs
    ADD CONSTRAINT telemetry_latest_value_rebuild_runs_pkey PRIMARY KEY (rebuild_run_id);

--
-- Name: telemetry_latest_values telemetry_latest_values_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_values
    ADD CONSTRAINT telemetry_latest_values_pkey PRIMARY KEY (id);

--
-- Name: telemetry_limit_evaluation_runs telemetry_limit_evaluation_runs_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_limit_evaluation_runs
    ADD CONSTRAINT telemetry_limit_evaluation_runs_pkey PRIMARY KEY (limit_run_id);

--
-- Name: telemetry_limit_events telemetry_limit_events_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_limit_events
    ADD CONSTRAINT telemetry_limit_events_pkey PRIMARY KEY (limit_event_id);

--
-- Name: telemetry_observation_identity_decision_events telemetry_observation_identity_decision_events_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_observation_identity_decision_events
    ADD CONSTRAINT telemetry_observation_identity_decision_events_pkey PRIMARY KEY (decision_event_id);

--
-- Name: telemetry_observation_identity_states telemetry_observation_identity_states_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_observation_identity_states
    ADD CONSTRAINT telemetry_observation_identity_states_pkey PRIMARY KEY (observation_identity_id);

--
-- Name: telemetry_samples telemetry_samples_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_samples
    ADD CONSTRAINT telemetry_samples_pkey PRIMARY KEY (sample_id);

--
-- Name: transport_action_requests transport_action_requests_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.transport_action_requests
    ADD CONSTRAINT transport_action_requests_pkey PRIMARY KEY (action_request_id);

--
-- Name: transport_capability_records transport_capability_records_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.transport_capability_records
    ADD CONSTRAINT transport_capability_records_pkey PRIMARY KEY (transport_record_id);

--
-- Name: transport_timer_events transport_timer_events_pkey; Type: CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.transport_timer_events
    ADD CONSTRAINT transport_timer_events_pkey PRIMARY KEY (timer_event_id);

--
-- Name: active_limit_definitions_definition_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX active_limit_definitions_definition_idx ON data.active_limit_definitions USING btree (mission_id, limit_definition_id, limit_definition_version);

--
-- Name: active_limit_definitions_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX active_limit_definitions_scope_idx ON data.active_limit_definitions USING btree (organization_id, mission_id, point_id, limit_set_name);

--
-- Name: alarm_episode_events_episode_id_at_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX alarm_episode_events_episode_id_at_index ON data.alarm_episode_events USING btree (episode_id, at);

--
-- Name: alarm_episode_events_latest_change_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX alarm_episode_events_latest_change_idx ON data.alarm_episode_events USING btree (mission_id, at DESC, event_id DESC) WHERE ((kind)::text = ANY (ARRAY[('raised'::character varying)::text, ('escalated'::character varying)::text, ('deescalated'::character varying)::text, ('cleared'::character varying)::text]));

--
-- Name: alarm_episode_events_source_ref_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX alarm_episode_events_source_ref_idx ON data.alarm_episode_events USING btree (mission_id, source_ref) WHERE (source_ref IS NOT NULL);

--
-- Name: alarm_episodes_mission_id_spacecraft_id_opened_at_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX alarm_episodes_mission_id_spacecraft_id_opened_at_index ON data.alarm_episodes USING btree (mission_id, spacecraft_id, opened_at);

--
-- Name: alarm_episodes_mission_id_state_severity_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX alarm_episodes_mission_id_state_severity_index ON data.alarm_episodes USING btree (mission_id, state, severity);

--
-- Name: alarm_episodes_one_active_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX alarm_episodes_one_active_idx ON data.alarm_episodes USING btree (mission_id, spacecraft_scope_id, source, subject_key) WHERE ((state)::text = 'active'::text);

--
-- Name: combined_downlink_records_mission_id_realized_contact_id_observ; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX combined_downlink_records_mission_id_realized_contact_id_observ ON data.combined_downlink_records USING btree (mission_id, realized_contact_id, observation_key);

--
-- Name: data_source_health_events_data_source_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_health_events_data_source_idx ON data.data_source_health_events USING btree (data_source_id);

--
-- Name: data_source_health_events_key_observed_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_health_events_key_observed_idx ON data.data_source_health_events USING btree (source_health_key, observed_at);

--
-- Name: data_source_health_events_replay_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_health_events_replay_idx ON data.data_source_health_events USING btree (organization_id, mission_id, replay_run_id);

--
-- Name: data_source_health_events_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_health_events_scope_idx ON data.data_source_health_events USING btree (organization_id, mission_id, logical_source);

--
-- Name: data_source_health_statuses_data_source_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_health_statuses_data_source_idx ON data.data_source_health_statuses USING btree (data_source_id);

--
-- Name: data_source_health_statuses_replay_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_health_statuses_replay_idx ON data.data_source_health_statuses USING btree (organization_id, mission_id, replay_run_id);

--
-- Name: data_source_health_statuses_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_health_statuses_scope_idx ON data.data_source_health_statuses USING btree (organization_id, mission_id, logical_source);

--
-- Name: data_source_watermark_events_data_source_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_watermark_events_data_source_idx ON data.data_source_watermark_events USING btree (data_source_id);

--
-- Name: data_source_watermark_events_key_observed_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_watermark_events_key_observed_idx ON data.data_source_watermark_events USING btree (source_watermark_key, observed_at);

--
-- Name: data_source_watermark_events_observed_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_watermark_events_observed_idx ON data.data_source_watermark_events USING btree (observed_at);

--
-- Name: data_source_watermark_events_replay_run_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_watermark_events_replay_run_idx ON data.data_source_watermark_events USING btree (mission_id, replay_run_id);

--
-- Name: data_source_watermark_events_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_watermark_events_scope_idx ON data.data_source_watermark_events USING btree (organization_id, mission_id, logical_source);

--
-- Name: data_source_watermark_statuses_data_source_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_watermark_statuses_data_source_idx ON data.data_source_watermark_statuses USING btree (data_source_id);

--
-- Name: data_source_watermark_statuses_event_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_watermark_statuses_event_idx ON data.data_source_watermark_statuses USING btree (source_watermark_event_id);

--
-- Name: data_source_watermark_statuses_replay_run_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_watermark_statuses_replay_run_idx ON data.data_source_watermark_statuses USING btree (mission_id, replay_run_id);

--
-- Name: data_source_watermark_statuses_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX data_source_watermark_statuses_scope_idx ON data.data_source_watermark_statuses USING btree (organization_id, mission_id, logical_source);

--
-- Name: derived_telemetry_evaluation_runs_mission_id_inserted_at_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX derived_telemetry_evaluation_runs_mission_id_inserted_at_index ON data.derived_telemetry_evaluation_runs USING btree (mission_id, inserted_at);

--
-- Name: derived_telemetry_latest_value_rebuild_runs_mission_id_inserted; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX derived_telemetry_latest_value_rebuild_runs_mission_id_inserted ON data.derived_telemetry_latest_value_rebuild_runs USING btree (mission_id, inserted_at);

--
-- Name: derived_telemetry_latest_values_mission_id_point_name_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX derived_telemetry_latest_values_mission_id_point_name_index ON data.derived_telemetry_latest_values USING btree (mission_id, point_name);

--
-- Name: derived_telemetry_latest_values_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX derived_telemetry_latest_values_scope_idx ON data.derived_telemetry_latest_values USING btree (mission_id, spacecraft_scope_id, point_id);

--
-- Name: derived_telemetry_samples_mission_id_point_id_receipt_time_inde; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX derived_telemetry_samples_mission_id_point_id_receipt_time_inde ON data.derived_telemetry_samples USING btree (mission_id, point_id, receipt_time);

--
-- Name: derived_telemetry_samples_mission_id_receipt_time_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX derived_telemetry_samples_mission_id_receipt_time_index ON data.derived_telemetry_samples USING btree (mission_id, receipt_time);

--
-- Name: derived_telemetry_samples_trigger_sample_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX derived_telemetry_samples_trigger_sample_id_index ON data.derived_telemetry_samples USING btree (trigger_sample_id);

--
-- Name: downlink_diagnostics_mission_id_realized_contact_id_observation; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX downlink_diagnostics_mission_id_realized_contact_id_observation ON data.downlink_diagnostics USING btree (mission_id, realized_contact_id, observation_key);

--
-- Name: downlink_diagnostics_mission_id_realized_contact_id_path_id_ind; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX downlink_diagnostics_mission_id_realized_contact_id_path_id_ind ON data.downlink_diagnostics USING btree (mission_id, realized_contact_id, path_id);

--
-- Name: downlink_observations_mission_id_realized_contact_id_observatio; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX downlink_observations_mission_id_realized_contact_id_observatio ON data.downlink_observations USING btree (mission_id, realized_contact_id, observation_key);

--
-- Name: downlink_observations_mission_id_realized_contact_id_path_id_in; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX downlink_observations_mission_id_realized_contact_id_path_id_in ON data.downlink_observations USING btree (mission_id, realized_contact_id, path_id);

--
-- Name: governed_limit_definitions_mission_id_point_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX governed_limit_definitions_mission_id_point_id_index ON data.governed_limit_definitions USING btree (mission_id, point_id);

--
-- Name: governed_limit_definitions_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX governed_limit_definitions_scope_idx ON data.governed_limit_definitions USING btree (mission_id, limit_definition_id, version);

--
-- Name: ingress_archive_evidence_entries_mission_id_realized_contact_id; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_mission_id_realized_contact_id ON data.ingress_archive_evidence_entries USING btree (mission_id, realized_contact_id, receipt_time);

--
-- Name: ingress_archive_evidence_entries_mission_id_receipt_time_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_mission_id_receipt_time_index ON data.ingress_archive_evidence_entries USING btree (mission_id, receipt_time);

--
-- Name: ingress_archive_evidence_entries_mission_id_source_ref_receipt_; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_mission_id_source_ref_receipt_ ON data.ingress_archive_evidence_entries USING btree (mission_id, source_ref, receipt_time);

--
-- Name: ingress_archive_evidence_entries_mission_id_spacecraft_id_recei; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_mission_id_spacecraft_id_recei ON data.ingress_archive_evidence_entries USING btree (mission_id, spacecraft_id, receipt_time);

--
-- Name: ingress_archive_evidence_entries_object_key_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_object_key_index ON data.ingress_archive_evidence_entries USING btree (object_key);

--
-- Name: ingress_archive_evidence_entries_receipt_time_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_receipt_time_index ON data.ingress_archive_evidence_entries USING brin (receipt_time);

--
-- Name: ingress_archive_evidence_entries_segment_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_segment_id_index ON data.ingress_archive_evidence_entries USING btree (segment_id);

--
-- Name: ingress_raw_evidence_mission_id_receipt_time_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX ingress_raw_evidence_mission_id_receipt_time_index ON data.ingress_raw_evidence USING btree (mission_id, receipt_time);

--
-- Name: ingress_raw_evidence_source_endpoint_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX ingress_raw_evidence_source_endpoint_idx ON data.ingress_raw_evidence USING btree (mission_id, source_endpoint_ref);

--
-- Name: limit_definition_lifecycle_events_definition_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX limit_definition_lifecycle_events_definition_idx ON data.limit_definition_lifecycle_events USING btree (mission_id, limit_definition_id, limit_definition_version);

--
-- Name: limit_definition_lifecycle_events_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX limit_definition_lifecycle_events_scope_idx ON data.limit_definition_lifecycle_events USING btree (organization_id, mission_id, point_id, limit_set_name);

--
-- Name: managed_action_requests_evidence_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX managed_action_requests_evidence_id_index ON data.managed_action_requests USING btree (evidence_id);

--
-- Name: managed_action_requests_mission_id_capability_instance_id_reque; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX managed_action_requests_mission_id_capability_instance_id_reque ON data.managed_action_requests USING btree (mission_id, capability_instance_id, requested_at);

--
-- Name: managed_action_requests_packet_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX managed_action_requests_packet_id_index ON data.managed_action_requests USING btree (packet_id);

--
-- Name: managed_capability_records_evidence_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX managed_capability_records_evidence_id_index ON data.managed_capability_records USING btree (evidence_id);

--
-- Name: managed_capability_records_mission_id_capability_instance_id_re; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX managed_capability_records_mission_id_capability_instance_id_re ON data.managed_capability_records USING btree (mission_id, capability_instance_id, recorded_at);

--
-- Name: managed_capability_records_packet_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX managed_capability_records_packet_id_index ON data.managed_capability_records USING btree (packet_id);

--
-- Name: managed_timer_events_evidence_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX managed_timer_events_evidence_id_index ON data.managed_timer_events USING btree (evidence_id);

--
-- Name: managed_timer_events_mission_id_capability_instance_id_occurred; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX managed_timer_events_mission_id_capability_instance_id_occurred ON data.managed_timer_events USING btree (mission_id, capability_instance_id, occurred_at);

--
-- Name: managed_timer_events_packet_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX managed_timer_events_packet_id_index ON data.managed_timer_events USING btree (packet_id);

--
-- Name: partition_stream_keys_stream_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX partition_stream_keys_stream_idx ON data.partition_stream_keys USING btree (mission_id, partition_id, stream_key);

--
-- Name: protocol_anomalies_anomaly_kind_protocol_family_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_anomalies_anomaly_kind_protocol_family_index ON data.protocol_anomalies USING btree (anomaly_kind, protocol_family);

--
-- Name: protocol_anomalies_mission_id_evidence_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_anomalies_mission_id_evidence_id_index ON data.protocol_anomalies USING btree (mission_id, evidence_id);

--
-- Name: protocol_anomalies_mission_recorded_at_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_anomalies_mission_recorded_at_idx ON data.protocol_anomalies USING btree (organization_id, mission_id, recorded_at DESC, anomaly_id DESC);

--
-- Name: protocol_anomalies_organization_id_mission_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_anomalies_organization_id_mission_id_index ON data.protocol_anomalies USING btree (organization_id, mission_id);

--
-- Name: protocol_anomalies_recorded_at_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_anomalies_recorded_at_idx ON data.protocol_anomalies USING btree (recorded_at, anomaly_id);

--
-- Name: protocol_anomalies_source_endpoint_ref_protocol_family_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_anomalies_source_endpoint_ref_protocol_family_index ON data.protocol_anomalies USING btree (source_endpoint_ref, protocol_family);

--
-- Name: protocol_archive_quarantine_expiry_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_archive_quarantine_expiry_idx ON data.protocol_archive_quarantine USING btree (COALESCE(receipt_time, first_seen_at));

--
-- Name: protocol_archive_quarantine_item_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_archive_quarantine_item_idx ON data.protocol_archive_quarantine USING btree (mission_id, realized_contact_id, error_code);

--
-- Name: protocol_archive_quarantine_record_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX protocol_archive_quarantine_record_idx ON data.protocol_archive_quarantine USING btree (mission_id, record_kind, record_id);

--
-- Name: protocol_archive_quarantine_resolved_at_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_archive_quarantine_resolved_at_idx ON data.protocol_archive_quarantine_resolutions USING btree (resolved_at);

--
-- Name: protocol_archive_quarantine_resolved_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_archive_quarantine_resolved_idx ON data.protocol_archive_quarantine_resolutions USING btree (mission_id, resolved_at);

--
-- Name: protocol_archive_record_identities_segment_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_archive_record_identities_segment_id_index ON data.protocol_archive_record_identities USING btree (segment_id);

--
-- Name: protocol_archive_segments_archive_backend_mission_id_first_rece; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_archive_segments_archive_backend_mission_id_first_rece ON data.protocol_archive_segments USING btree (archive_backend, mission_id, first_receipt_time, last_receipt_time);

--
-- Name: protocol_archive_segments_evidence_ids_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_archive_segments_evidence_ids_index ON data.protocol_archive_segments USING gin (evidence_ids);

--
-- Name: protocol_archive_segments_last_receipt_brin; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_archive_segments_last_receipt_brin ON data.protocol_archive_segments USING brin (last_receipt_time);

--
-- Name: protocol_archive_segments_object_key_index; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX protocol_archive_segments_object_key_index ON data.protocol_archive_segments USING btree (object_key);

--
-- Name: protocol_packet_records_mission_id_apid_sequence_count_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_packet_records_mission_id_apid_sequence_count_index ON data.protocol_packet_records USING btree (mission_id, apid, sequence_count);

--
-- Name: protocol_packet_records_mission_id_receipt_time_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_packet_records_mission_id_receipt_time_index ON data.protocol_packet_records USING btree (mission_id, receipt_time);

--
-- Name: protocol_packet_records_source_endpoint_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_packet_records_source_endpoint_idx ON data.protocol_packet_records USING btree (mission_id, source_endpoint_ref);

--
-- Name: protocol_transfer_frame_records_mission_id_evidence_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_transfer_frame_records_mission_id_evidence_id_index ON data.protocol_transfer_frame_records USING btree (mission_id, evidence_id);

--
-- Name: protocol_transfer_frame_records_organization_id_mission_id_inde; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_transfer_frame_records_organization_id_mission_id_inde ON data.protocol_transfer_frame_records USING btree (organization_id, mission_id);

--
-- Name: protocol_transfer_frame_records_scid_vcid_frame_seq_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_transfer_frame_records_scid_vcid_frame_seq_index ON data.protocol_transfer_frame_records USING btree (scid, vcid, frame_seq);

--
-- Name: protocol_transfer_frame_records_source_endpoint_ref_protocol_fa; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX protocol_transfer_frame_records_source_endpoint_ref_protocol_fa ON data.protocol_transfer_frame_records USING btree (source_endpoint_ref, protocol_family);

--
-- Name: replay_dispatch_decisions_replay_run_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX replay_dispatch_decisions_replay_run_id_index ON data.replay_dispatch_decisions USING btree (replay_run_id);

--
-- Name: replay_dispatch_work_items_dispatch_decision_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX replay_dispatch_work_items_dispatch_decision_id_index ON data.replay_dispatch_work_items USING btree (dispatch_decision_id);

--
-- Name: replay_managed_action_requests_replay_run_id_capability_instanc; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX replay_managed_action_requests_replay_run_id_capability_instanc ON data.replay_managed_action_requests USING btree (replay_run_id, capability_instance_id);

--
-- Name: replay_managed_action_requests_replay_run_id_requested_at_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX replay_managed_action_requests_replay_run_id_requested_at_index ON data.replay_managed_action_requests USING btree (replay_run_id, requested_at);

--
-- Name: replay_managed_capability_records_replay_run_id_capability_inst; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX replay_managed_capability_records_replay_run_id_capability_inst ON data.replay_managed_capability_records USING btree (replay_run_id, capability_instance_id);

--
-- Name: replay_managed_capability_records_replay_run_id_recorded_at_ind; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX replay_managed_capability_records_replay_run_id_recorded_at_ind ON data.replay_managed_capability_records USING btree (replay_run_id, recorded_at);

--
-- Name: replay_managed_timer_events_replay_run_id_capability_instance_i; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX replay_managed_timer_events_replay_run_id_capability_instance_i ON data.replay_managed_timer_events USING btree (replay_run_id, capability_instance_id);

--
-- Name: replay_managed_timer_events_replay_run_id_occurred_at_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX replay_managed_timer_events_replay_run_id_occurred_at_index ON data.replay_managed_timer_events USING btree (replay_run_id, occurred_at);

--
-- Name: replay_runs_mission_id_inserted_at_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX replay_runs_mission_id_inserted_at_index ON data.replay_runs USING btree (mission_id, inserted_at);

--
-- Name: replay_telemetry_samples_replay_run_id_point_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX replay_telemetry_samples_replay_run_id_point_id_index ON data.replay_telemetry_samples USING btree (replay_run_id, point_id);

--
-- Name: semantic_alarm_acknowledgements_transition_id_acknowledged_at_i; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX semantic_alarm_acknowledgements_transition_id_acknowledged_at_i ON data.semantic_alarm_acknowledgements USING btree (transition_id, acknowledged_at);

--
-- Name: semantic_alarm_transitions_mission_id_parameter_id_receipt_time; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX semantic_alarm_transitions_mission_id_parameter_id_receipt_time ON data.semantic_alarm_transitions USING btree (mission_id, parameter_id, receipt_time);

--
-- Name: semantic_alarm_transitions_organization_id_mission_id_receipt_t; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX semantic_alarm_transitions_organization_id_mission_id_receipt_t ON data.semantic_alarm_transitions USING btree (organization_id, mission_id, receipt_time);

--
-- Name: semantic_alarm_transitions_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX semantic_alarm_transitions_scope_idx ON data.semantic_alarm_transitions USING btree (organization_id, mission_id, transition_id);

--
-- Name: semantic_latest_alarm_states_active_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX semantic_latest_alarm_states_active_idx ON data.semantic_latest_alarm_states USING btree (organization_id, mission_id, spacecraft_id, (
CASE
    WHEN ((effective_state)::text = ANY (ARRAY[('distress'::character varying)::text, ('critical'::character varying)::text, ('severe'::character varying)::text])) THEN 2
    ELSE 1
END) DESC, receipt_time DESC) WHERE (((effective_state)::text = ANY (ARRAY[('watch'::character varying)::text, ('warning'::character varying)::text, ('distress'::character varying)::text, ('critical'::character varying)::text, ('severe'::character varying)::text])) AND (spacecraft_id IS NOT NULL));

--
-- Name: semantic_latest_alarm_states_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX semantic_latest_alarm_states_scope_idx ON data.semantic_latest_alarm_states USING btree (mission_id, spacecraft_scope_id, parameter_id, policy_id);

--
-- Name: semantic_monitoring_evaluations_mission_id_parameter_id_receipt; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX semantic_monitoring_evaluations_mission_id_parameter_id_receipt ON data.semantic_monitoring_evaluations USING btree (mission_id, parameter_id, receipt_time);

--
-- Name: semantic_monitoring_evaluations_organization_id_mission_id_rece; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX semantic_monitoring_evaluations_organization_id_mission_id_rece ON data.semantic_monitoring_evaluations USING btree (organization_id, mission_id, receipt_time);

--
-- Name: semantic_monitoring_evaluations_policy_id_update_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX semantic_monitoring_evaluations_policy_id_update_id_index ON data.semantic_monitoring_evaluations USING btree (policy_id, update_id);

--
-- Name: telemetry_identity_decision_events_identity_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_identity_decision_events_identity_idx ON data.telemetry_observation_identity_decision_events USING btree (organization_id, mission_id, observation_identity_id, occurred_at);

--
-- Name: telemetry_identity_decision_events_replay_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_identity_decision_events_replay_idx ON data.telemetry_observation_identity_decision_events USING btree (organization_id, mission_id, replay_run_id);

--
-- Name: telemetry_identity_decision_events_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_identity_decision_events_scope_idx ON data.telemetry_observation_identity_decision_events USING btree (organization_id, mission_id, occurred_at);

--
-- Name: telemetry_latest_limit_state_rebuild_runs_mission_id_inserted_a; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_latest_limit_state_rebuild_runs_mission_id_inserted_a ON data.telemetry_latest_limit_state_rebuild_runs USING btree (mission_id, inserted_at);

--
-- Name: telemetry_latest_limit_states_active_order_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_latest_limit_states_active_order_idx ON data.telemetry_latest_limit_states USING btree (mission_id, (
CASE normalized_state
    WHEN 'red'::text THEN 0
    WHEN 'yellow'::text THEN 1
    WHEN 'blue'::text THEN 2
    ELSE 3
END), receipt_time DESC, COALESCE(spacecraft_id, ''::character varying), point_id) WHERE violation;

--
-- Name: telemetry_latest_limit_states_mission_id_point_name_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_latest_limit_states_mission_id_point_name_index ON data.telemetry_latest_limit_states USING btree (mission_id, point_name);

--
-- Name: telemetry_latest_limit_states_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX telemetry_latest_limit_states_scope_idx ON data.telemetry_latest_limit_states USING btree (mission_id, spacecraft_scope_id, point_id);

--
-- Name: telemetry_latest_value_rebuild_runs_mission_id_inserted_at_inde; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_latest_value_rebuild_runs_mission_id_inserted_at_inde ON data.telemetry_latest_value_rebuild_runs USING btree (mission_id, inserted_at);

--
-- Name: telemetry_latest_values_mission_id_point_name_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_latest_values_mission_id_point_name_index ON data.telemetry_latest_values USING btree (mission_id, point_name);

--
-- Name: telemetry_latest_values_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX telemetry_latest_values_scope_idx ON data.telemetry_latest_values USING btree (mission_id, spacecraft_scope_id, point_id, realm, data_source_id, binding_id);

--
-- Name: telemetry_latest_values_source_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_latest_values_source_idx ON data.telemetry_latest_values USING btree (mission_id, realm, data_source_id, binding_id);

--
-- Name: telemetry_limit_evaluation_runs_mission_id_inserted_at_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_limit_evaluation_runs_mission_id_inserted_at_index ON data.telemetry_limit_evaluation_runs USING btree (mission_id, inserted_at);

--
-- Name: telemetry_limit_events_crossing_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_limit_events_crossing_idx ON data.telemetry_limit_events USING btree (mission_id, spacecraft_id, point_id, receipt_time DESC, limit_event_id DESC);

--
-- Name: telemetry_limit_events_mission_id_point_id_receipt_time_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_limit_events_mission_id_point_id_receipt_time_index ON data.telemetry_limit_events USING btree (mission_id, point_id, receipt_time);

--
-- Name: telemetry_limit_events_mission_id_receipt_time_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_limit_events_mission_id_receipt_time_index ON data.telemetry_limit_events USING btree (mission_id, receipt_time);

--
-- Name: telemetry_limit_events_mission_id_source_sample_type_sample_id_; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_limit_events_mission_id_source_sample_type_sample_id_ ON data.telemetry_limit_events USING btree (mission_id, source_sample_type, sample_id);

--
-- Name: telemetry_observation_identity_states_replay_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_observation_identity_states_replay_idx ON data.telemetry_observation_identity_states USING btree (organization_id, mission_id, replay_run_id);

--
-- Name: telemetry_observation_identity_states_scope_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_observation_identity_states_scope_idx ON data.telemetry_observation_identity_states USING btree (mission_id, realm, observable_id);

--
-- Name: telemetry_observation_identity_states_validity_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_observation_identity_states_validity_idx ON data.telemetry_observation_identity_states USING btree (mission_id, validity_state);

--
-- Name: telemetry_samples_mission_id_receipt_time_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_samples_mission_id_receipt_time_index ON data.telemetry_samples USING btree (mission_id, receipt_time);

--
-- Name: telemetry_samples_point_id_receipt_time_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX telemetry_samples_point_id_receipt_time_index ON data.telemetry_samples USING btree (point_id, receipt_time);

--
-- Name: transport_action_requests_mission_id_capability_instance_id_ind; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX transport_action_requests_mission_id_capability_instance_id_ind ON data.transport_action_requests USING btree (mission_id, capability_instance_id);

--
-- Name: transport_action_requests_mission_id_command_release_attempt_id; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX transport_action_requests_mission_id_command_release_attempt_id ON data.transport_action_requests USING btree (mission_id, command_release_attempt_id);

--
-- Name: transport_action_requests_mission_id_command_request_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX transport_action_requests_mission_id_command_request_id_index ON data.transport_action_requests USING btree (mission_id, command_request_id);

--
-- Name: transport_action_requests_mission_id_realized_contact_id_path_i; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX transport_action_requests_mission_id_realized_contact_id_path_i ON data.transport_action_requests USING btree (mission_id, realized_contact_id, path_id);

--
-- Name: transport_capability_records_mission_id_capability_instance_id_; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX transport_capability_records_mission_id_capability_instance_id_ ON data.transport_capability_records USING btree (mission_id, capability_instance_id);

--
-- Name: transport_capability_records_mission_id_realized_contact_id_pat; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX transport_capability_records_mission_id_realized_contact_id_pat ON data.transport_capability_records USING btree (mission_id, realized_contact_id, path_id);

--
-- Name: transport_protocol_checkpoint_order_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX transport_protocol_checkpoint_order_idx ON data.transport_capability_records USING btree (((metadata ->> 'resource_id'::text)), (((metadata ->> 'checkpoint_revision'::text))::bigint)) WHERE ((event_kind)::text = 'protocol_checkpoint'::text);

--
-- Name: transport_protocol_checkpoint_revision_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX transport_protocol_checkpoint_revision_idx ON data.transport_capability_records USING btree (((metadata ->> 'resource_id'::text)), ((metadata ->> 'checkpoint_revision'::text))) WHERE ((event_kind)::text = 'protocol_checkpoint'::text);

--
-- Name: transport_send_recovery_operation_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE UNIQUE INDEX transport_send_recovery_operation_idx ON data.transport_action_requests USING btree (((metadata ->> 'resource_id'::text)), ((metadata ->> 'recovery_operation_id'::text))) WHERE (((action_kind)::text = 'provider_send_prepared'::text) AND ((metadata ->> 'recovery_operation_id'::text) IS NOT NULL));

--
-- Name: transport_send_resource_status_idx; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX transport_send_resource_status_idx ON data.transport_action_requests USING btree (((metadata ->> 'resource_id'::text)), ((metadata ->> 'send_status'::text))) WHERE ((action_kind)::text = 'provider_send_prepared'::text);

--
-- Name: transport_timer_events_mission_id_capability_instance_id_index; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX transport_timer_events_mission_id_capability_instance_id_index ON data.transport_timer_events USING btree (mission_id, capability_instance_id);

--
-- Name: transport_timer_events_mission_id_realized_contact_id_path_id_i; Type: INDEX; Schema: data; Owner: -
--

CREATE INDEX transport_timer_events_mission_id_realized_contact_id_path_id_i ON data.transport_timer_events USING btree (mission_id, realized_contact_id, path_id);

--
-- Name: alarm_episode_events sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.alarm_episode_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: alarm_episodes sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.alarm_episodes FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: combined_downlink_records sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.combined_downlink_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: derived_telemetry_evaluation_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.derived_telemetry_evaluation_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: derived_telemetry_latest_value_rebuild_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.derived_telemetry_latest_value_rebuild_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: derived_telemetry_latest_values sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.derived_telemetry_latest_values FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: derived_telemetry_samples sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.derived_telemetry_samples FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: downlink_diagnostics sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.downlink_diagnostics FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: downlink_observations sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.downlink_observations FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: governed_limit_definitions sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.governed_limit_definitions FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: ingress_raw_evidence sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.ingress_raw_evidence FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: managed_action_requests sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.managed_action_requests FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: managed_capability_records sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.managed_capability_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: managed_timer_events sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.managed_timer_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: protocol_anomalies sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.protocol_anomalies FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: protocol_packet_records sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.protocol_packet_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: protocol_transfer_frame_records sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.protocol_transfer_frame_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: replay_managed_action_requests sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.replay_managed_action_requests FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: replay_managed_capability_records sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.replay_managed_capability_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: replay_managed_timer_events sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.replay_managed_timer_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: replay_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.replay_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: replay_telemetry_samples sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.replay_telemetry_samples FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_latest_limit_state_rebuild_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.telemetry_latest_limit_state_rebuild_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_latest_limit_states sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.telemetry_latest_limit_states FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_latest_value_rebuild_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.telemetry_latest_value_rebuild_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_latest_values sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.telemetry_latest_values FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_limit_evaluation_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.telemetry_limit_evaluation_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_limit_events sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.telemetry_limit_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_samples sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.telemetry_samples FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: transport_action_requests sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.transport_action_requests FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: transport_capability_records sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.transport_capability_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: transport_timer_events sync_organization_id_from_mission; Type: TRIGGER; Schema: data; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON data.transport_timer_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: alarm_episode_events alarm_episode_events_episode_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.alarm_episode_events
    ADD CONSTRAINT alarm_episode_events_episode_id_fkey FOREIGN KEY (episode_id) REFERENCES data.alarm_episodes(episode_id) ON DELETE CASCADE;

--
-- Name: alarm_episode_events alarm_episode_events_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.alarm_episode_events
    ADD CONSTRAINT alarm_episode_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: alarm_episodes alarm_episodes_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.alarm_episodes
    ADD CONSTRAINT alarm_episodes_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: combined_downlink_records combined_downlink_records_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.combined_downlink_records
    ADD CONSTRAINT combined_downlink_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: derived_telemetry_evaluation_runs derived_telemetry_evaluation_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.derived_telemetry_evaluation_runs
    ADD CONSTRAINT derived_telemetry_evaluation_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: derived_telemetry_latest_value_rebuild_runs derived_telemetry_latest_value_rebuild_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.derived_telemetry_latest_value_rebuild_runs
    ADD CONSTRAINT derived_telemetry_latest_value_rebuild_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: derived_telemetry_latest_values derived_telemetry_latest_values_derived_sample_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.derived_telemetry_latest_values
    ADD CONSTRAINT derived_telemetry_latest_values_derived_sample_id_fkey FOREIGN KEY (derived_sample_id) REFERENCES data.derived_telemetry_samples(derived_sample_id) ON DELETE CASCADE;

--
-- Name: derived_telemetry_latest_values derived_telemetry_latest_values_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.derived_telemetry_latest_values
    ADD CONSTRAINT derived_telemetry_latest_values_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: derived_telemetry_samples derived_telemetry_samples_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.derived_telemetry_samples
    ADD CONSTRAINT derived_telemetry_samples_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: derived_telemetry_samples derived_telemetry_samples_trigger_sample_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.derived_telemetry_samples
    ADD CONSTRAINT derived_telemetry_samples_trigger_sample_id_fkey FOREIGN KEY (trigger_sample_id) REFERENCES data.telemetry_samples(sample_id) ON DELETE CASCADE;

--
-- Name: downlink_diagnostics downlink_diagnostics_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.downlink_diagnostics
    ADD CONSTRAINT downlink_diagnostics_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: downlink_observations downlink_observations_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.downlink_observations
    ADD CONSTRAINT downlink_observations_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: governed_limit_definitions governed_limit_definitions_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.governed_limit_definitions
    ADD CONSTRAINT governed_limit_definitions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: ingress_raw_evidence ingress_raw_evidence_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.ingress_raw_evidence
    ADD CONSTRAINT ingress_raw_evidence_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: managed_action_requests managed_action_requests_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.managed_action_requests
    ADD CONSTRAINT managed_action_requests_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: managed_capability_records managed_capability_records_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.managed_capability_records
    ADD CONSTRAINT managed_capability_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: managed_timer_events managed_timer_events_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.managed_timer_events
    ADD CONSTRAINT managed_timer_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: protocol_anomalies protocol_anomalies_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_anomalies
    ADD CONSTRAINT protocol_anomalies_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: protocol_archive_record_identities protocol_archive_record_identities_segment_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_archive_record_identities
    ADD CONSTRAINT protocol_archive_record_identities_segment_id_fkey FOREIGN KEY (segment_id) REFERENCES data.protocol_archive_segments(id) ON DELETE CASCADE;

--
-- Name: protocol_packet_records protocol_packet_records_evidence_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_packet_records
    ADD CONSTRAINT protocol_packet_records_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES data.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: protocol_packet_records protocol_packet_records_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_packet_records
    ADD CONSTRAINT protocol_packet_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: protocol_transfer_frame_records protocol_transfer_frame_records_evidence_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_transfer_frame_records
    ADD CONSTRAINT protocol_transfer_frame_records_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES data.ingress_raw_evidence(evidence_id);

--
-- Name: protocol_transfer_frame_records protocol_transfer_frame_records_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.protocol_transfer_frame_records
    ADD CONSTRAINT protocol_transfer_frame_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_dispatch_decisions replay_dispatch_decisions_evidence_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_dispatch_decisions
    ADD CONSTRAINT replay_dispatch_decisions_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES data.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: replay_dispatch_decisions replay_dispatch_decisions_replay_run_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_dispatch_decisions
    ADD CONSTRAINT replay_dispatch_decisions_replay_run_id_fkey FOREIGN KEY (replay_run_id) REFERENCES data.replay_runs(replay_run_id) ON DELETE CASCADE;

--
-- Name: replay_dispatch_work_items replay_dispatch_work_items_dispatch_decision_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_dispatch_work_items
    ADD CONSTRAINT replay_dispatch_work_items_dispatch_decision_id_fkey FOREIGN KEY (dispatch_decision_id) REFERENCES data.replay_dispatch_decisions(dispatch_decision_id) ON DELETE CASCADE;

--
-- Name: replay_managed_action_requests replay_managed_action_requests_evidence_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_action_requests
    ADD CONSTRAINT replay_managed_action_requests_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES data.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: replay_managed_action_requests replay_managed_action_requests_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_action_requests
    ADD CONSTRAINT replay_managed_action_requests_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_managed_action_requests replay_managed_action_requests_replay_run_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_action_requests
    ADD CONSTRAINT replay_managed_action_requests_replay_run_id_fkey FOREIGN KEY (replay_run_id) REFERENCES data.replay_runs(replay_run_id) ON DELETE CASCADE;

--
-- Name: replay_managed_capability_records replay_managed_capability_records_evidence_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_capability_records
    ADD CONSTRAINT replay_managed_capability_records_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES data.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: replay_managed_capability_records replay_managed_capability_records_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_capability_records
    ADD CONSTRAINT replay_managed_capability_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_managed_capability_records replay_managed_capability_records_replay_run_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_capability_records
    ADD CONSTRAINT replay_managed_capability_records_replay_run_id_fkey FOREIGN KEY (replay_run_id) REFERENCES data.replay_runs(replay_run_id) ON DELETE CASCADE;

--
-- Name: replay_managed_timer_events replay_managed_timer_events_evidence_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_timer_events
    ADD CONSTRAINT replay_managed_timer_events_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES data.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: replay_managed_timer_events replay_managed_timer_events_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_timer_events
    ADD CONSTRAINT replay_managed_timer_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_managed_timer_events replay_managed_timer_events_replay_run_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_managed_timer_events
    ADD CONSTRAINT replay_managed_timer_events_replay_run_id_fkey FOREIGN KEY (replay_run_id) REFERENCES data.replay_runs(replay_run_id) ON DELETE CASCADE;

--
-- Name: replay_runs replay_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_runs
    ADD CONSTRAINT replay_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_telemetry_samples replay_telemetry_samples_evidence_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_telemetry_samples
    ADD CONSTRAINT replay_telemetry_samples_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES data.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: replay_telemetry_samples replay_telemetry_samples_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_telemetry_samples
    ADD CONSTRAINT replay_telemetry_samples_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_telemetry_samples replay_telemetry_samples_replay_run_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.replay_telemetry_samples
    ADD CONSTRAINT replay_telemetry_samples_replay_run_id_fkey FOREIGN KEY (replay_run_id) REFERENCES data.replay_runs(replay_run_id) ON DELETE CASCADE;

--
-- Name: semantic_alarm_acknowledgements semantic_alarm_acknowledgements_transition_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_alarm_acknowledgements
    ADD CONSTRAINT semantic_alarm_acknowledgements_transition_id_fkey FOREIGN KEY (transition_id) REFERENCES data.semantic_alarm_transitions(transition_id) ON DELETE RESTRICT;

--
-- Name: semantic_alarm_transitions semantic_alarm_transitions_evaluation_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_alarm_transitions
    ADD CONSTRAINT semantic_alarm_transitions_evaluation_id_fkey FOREIGN KEY (evaluation_id) REFERENCES data.semantic_monitoring_evaluations(evaluation_id) ON DELETE CASCADE;

--
-- Name: semantic_fleet_alarm_summaries semantic_fleet_alarm_summaries_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_fleet_alarm_summaries
    ADD CONSTRAINT semantic_fleet_alarm_summaries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: semantic_live_policies semantic_live_policies_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_live_policies
    ADD CONSTRAINT semantic_live_policies_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: semantic_monitoring_evaluations semantic_monitoring_evaluations_mission_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.semantic_monitoring_evaluations
    ADD CONSTRAINT semantic_monitoring_evaluations_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: telemetry_fleet_limit_summaries telemetry_fleet_limit_summaries_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_fleet_limit_summaries
    ADD CONSTRAINT telemetry_fleet_limit_summaries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_latest_limit_state_rebuild_runs telemetry_latest_limit_state_rebuild_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_limit_state_rebuild_runs
    ADD CONSTRAINT telemetry_latest_limit_state_rebuild_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_latest_limit_states telemetry_latest_limit_states_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_limit_states
    ADD CONSTRAINT telemetry_latest_limit_states_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_latest_value_rebuild_runs telemetry_latest_value_rebuild_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_value_rebuild_runs
    ADD CONSTRAINT telemetry_latest_value_rebuild_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_latest_values telemetry_latest_values_evidence_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_values
    ADD CONSTRAINT telemetry_latest_values_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES data.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: telemetry_latest_values telemetry_latest_values_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_values
    ADD CONSTRAINT telemetry_latest_values_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_latest_values telemetry_latest_values_packet_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_latest_values
    ADD CONSTRAINT telemetry_latest_values_packet_id_fkey FOREIGN KEY (packet_id) REFERENCES data.protocol_packet_records(packet_id) ON DELETE CASCADE;

--
-- Name: telemetry_limit_evaluation_runs telemetry_limit_evaluation_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_limit_evaluation_runs
    ADD CONSTRAINT telemetry_limit_evaluation_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_limit_events telemetry_limit_events_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_limit_events
    ADD CONSTRAINT telemetry_limit_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_samples telemetry_samples_evidence_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_samples
    ADD CONSTRAINT telemetry_samples_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES data.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: telemetry_samples telemetry_samples_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_samples
    ADD CONSTRAINT telemetry_samples_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_samples telemetry_samples_packet_id_fkey; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.telemetry_samples
    ADD CONSTRAINT telemetry_samples_packet_id_fkey FOREIGN KEY (packet_id) REFERENCES data.protocol_packet_records(packet_id) ON DELETE CASCADE;

--
-- Name: transport_action_requests transport_action_requests_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.transport_action_requests
    ADD CONSTRAINT transport_action_requests_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: transport_capability_records transport_capability_records_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.transport_capability_records
    ADD CONSTRAINT transport_capability_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: transport_timer_events transport_timer_events_org_mission_fk; Type: FK CONSTRAINT; Schema: data; Owner: -
--

ALTER TABLE ONLY data.transport_timer_events
    ADD CONSTRAINT transport_timer_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- PostgreSQL database dump complete
--


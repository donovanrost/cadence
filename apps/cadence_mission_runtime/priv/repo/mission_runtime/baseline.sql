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
-- Name: mission_runtime; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA mission_runtime;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: combined_downlink_records; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.combined_downlink_records (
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
-- Name: downlink_diagnostics; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.downlink_diagnostics (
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
-- Name: downlink_observations; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.downlink_observations (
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
-- Name: ingress_archive_evidence_entries; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.ingress_archive_evidence_entries (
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
-- Name: ingress_raw_evidence; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.ingress_raw_evidence (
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
-- Name: managed_action_requests; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.managed_action_requests (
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
-- Name: managed_capability_records; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.managed_capability_records (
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
-- Name: managed_timer_events; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.managed_timer_events (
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
-- Name: partition_stream_keys; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.partition_stream_keys (
    ordinal bigint NOT NULL,
    mission_id text NOT NULL COLLATE pg_catalog."C",
    partition_id text NOT NULL COLLATE pg_catalog."C",
    stream_key text NOT NULL COLLATE pg_catalog."C",
    inserted_at timestamp without time zone DEFAULT now() NOT NULL
);

--
-- Name: partition_stream_keys_ordinal_seq; Type: SEQUENCE; Schema: mission_runtime; Owner: -
--

CREATE SEQUENCE mission_runtime.partition_stream_keys_ordinal_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: partition_stream_keys_ordinal_seq; Type: SEQUENCE OWNED BY; Schema: mission_runtime; Owner: -
--

ALTER SEQUENCE mission_runtime.partition_stream_keys_ordinal_seq OWNED BY mission_runtime.partition_stream_keys.ordinal;

--
-- Name: protocol_anomalies; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.protocol_anomalies (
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
-- Name: protocol_archive_quarantine; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.protocol_archive_quarantine (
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
-- Name: protocol_archive_quarantine_resolutions; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.protocol_archive_quarantine_resolutions (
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
-- Name: protocol_archive_record_identities; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.protocol_archive_record_identities (
    record_kind character varying(255) NOT NULL,
    record_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    content_sha256 bytea NOT NULL,
    segment_id bigint NOT NULL
);

--
-- Name: protocol_archive_segments; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.protocol_archive_segments (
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
-- Name: protocol_archive_segments_id_seq; Type: SEQUENCE; Schema: mission_runtime; Owner: -
--

CREATE SEQUENCE mission_runtime.protocol_archive_segments_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: protocol_archive_segments_id_seq; Type: SEQUENCE OWNED BY; Schema: mission_runtime; Owner: -
--

ALTER SEQUENCE mission_runtime.protocol_archive_segments_id_seq OWNED BY mission_runtime.protocol_archive_segments.id;

--
-- Name: protocol_packet_records; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.protocol_packet_records (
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
-- Name: protocol_transfer_frame_records; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.protocol_transfer_frame_records (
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
-- Name: replay_dispatch_decisions; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.replay_dispatch_decisions (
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
-- Name: replay_dispatch_work_items; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.replay_dispatch_work_items (
    id bigint NOT NULL,
    dispatch_decision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_rule_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    handler_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: replay_dispatch_work_items_id_seq; Type: SEQUENCE; Schema: mission_runtime; Owner: -
--

CREATE SEQUENCE mission_runtime.replay_dispatch_work_items_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: replay_dispatch_work_items_id_seq; Type: SEQUENCE OWNED BY; Schema: mission_runtime; Owner: -
--

ALTER SEQUENCE mission_runtime.replay_dispatch_work_items_id_seq OWNED BY mission_runtime.replay_dispatch_work_items.id;

--
-- Name: replay_managed_action_requests; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.replay_managed_action_requests (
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
-- Name: replay_managed_capability_records; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.replay_managed_capability_records (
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
-- Name: replay_managed_timer_events; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.replay_managed_timer_events (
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
-- Name: replay_runs; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.replay_runs (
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
-- Name: replay_telemetry_samples; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.replay_telemetry_samples (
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
-- Name: semantic_runtime_heads; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.semantic_runtime_heads (
    organization_scope_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    partition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    runtime_basis_sha256 character varying(255) NOT NULL,
    generation bigint NOT NULL,
    ownership_epoch bigint DEFAULT 0 NOT NULL
);

--
-- Name: semantic_runtime_snapshots; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.semantic_runtime_snapshots (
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
-- Name: transport_action_requests; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.transport_action_requests (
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
-- Name: transport_capability_records; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.transport_capability_records (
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
-- Name: transport_timer_events; Type: TABLE; Schema: mission_runtime; Owner: -
--

CREATE TABLE mission_runtime.transport_timer_events (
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
-- Name: partition_stream_keys ordinal; Type: DEFAULT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.partition_stream_keys ALTER COLUMN ordinal SET DEFAULT nextval('mission_runtime.partition_stream_keys_ordinal_seq'::regclass);

--
-- Name: protocol_archive_segments id; Type: DEFAULT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_archive_segments ALTER COLUMN id SET DEFAULT nextval('mission_runtime.protocol_archive_segments_id_seq'::regclass);

--
-- Name: replay_dispatch_work_items id; Type: DEFAULT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_dispatch_work_items ALTER COLUMN id SET DEFAULT nextval('mission_runtime.replay_dispatch_work_items_id_seq'::regclass);

--
-- Name: combined_downlink_records combined_downlink_records_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.combined_downlink_records
    ADD CONSTRAINT combined_downlink_records_pkey PRIMARY KEY (merged_record_id);

--
-- Name: downlink_diagnostics downlink_diagnostics_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.downlink_diagnostics
    ADD CONSTRAINT downlink_diagnostics_pkey PRIMARY KEY (diagnostic_id);

--
-- Name: downlink_observations downlink_observations_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.downlink_observations
    ADD CONSTRAINT downlink_observations_pkey PRIMARY KEY (observation_id);

--
-- Name: ingress_archive_evidence_entries ingress_archive_evidence_entries_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.ingress_archive_evidence_entries
    ADD CONSTRAINT ingress_archive_evidence_entries_pkey PRIMARY KEY (evidence_id);

--
-- Name: ingress_raw_evidence ingress_raw_evidence_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.ingress_raw_evidence
    ADD CONSTRAINT ingress_raw_evidence_pkey PRIMARY KEY (evidence_id);

--
-- Name: managed_action_requests managed_action_requests_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.managed_action_requests
    ADD CONSTRAINT managed_action_requests_pkey PRIMARY KEY (action_request_id);

--
-- Name: managed_capability_records managed_capability_records_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.managed_capability_records
    ADD CONSTRAINT managed_capability_records_pkey PRIMARY KEY (capability_record_id);

--
-- Name: managed_timer_events managed_timer_events_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.managed_timer_events
    ADD CONSTRAINT managed_timer_events_pkey PRIMARY KEY (timer_event_id);

--
-- Name: partition_stream_keys partition_stream_keys_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.partition_stream_keys
    ADD CONSTRAINT partition_stream_keys_pkey PRIMARY KEY (ordinal);

--
-- Name: protocol_anomalies protocol_anomalies_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_anomalies
    ADD CONSTRAINT protocol_anomalies_pkey PRIMARY KEY (anomaly_id);

--
-- Name: protocol_archive_quarantine protocol_archive_quarantine_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_archive_quarantine
    ADD CONSTRAINT protocol_archive_quarantine_pkey PRIMARY KEY (quarantine_entry_id);

--
-- Name: protocol_archive_quarantine_resolutions protocol_archive_quarantine_resolutions_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_archive_quarantine_resolutions
    ADD CONSTRAINT protocol_archive_quarantine_resolutions_pkey PRIMARY KEY (resolution_id);

--
-- Name: protocol_archive_record_identities protocol_archive_record_identities_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_archive_record_identities
    ADD CONSTRAINT protocol_archive_record_identities_pkey PRIMARY KEY (record_kind, record_id);

--
-- Name: protocol_archive_segments protocol_archive_segments_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_archive_segments
    ADD CONSTRAINT protocol_archive_segments_pkey PRIMARY KEY (id);

--
-- Name: protocol_packet_records protocol_packet_records_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_packet_records
    ADD CONSTRAINT protocol_packet_records_pkey PRIMARY KEY (packet_id);

--
-- Name: protocol_transfer_frame_records protocol_transfer_frame_records_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_transfer_frame_records
    ADD CONSTRAINT protocol_transfer_frame_records_pkey PRIMARY KEY (frame_record_id);

--
-- Name: replay_dispatch_decisions replay_dispatch_decisions_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_dispatch_decisions
    ADD CONSTRAINT replay_dispatch_decisions_pkey PRIMARY KEY (dispatch_decision_id);

--
-- Name: replay_dispatch_work_items replay_dispatch_work_items_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_dispatch_work_items
    ADD CONSTRAINT replay_dispatch_work_items_pkey PRIMARY KEY (id);

--
-- Name: replay_managed_action_requests replay_managed_action_requests_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_action_requests
    ADD CONSTRAINT replay_managed_action_requests_pkey PRIMARY KEY (action_request_id);

--
-- Name: replay_managed_capability_records replay_managed_capability_records_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_capability_records
    ADD CONSTRAINT replay_managed_capability_records_pkey PRIMARY KEY (capability_record_id);

--
-- Name: replay_managed_timer_events replay_managed_timer_events_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_timer_events
    ADD CONSTRAINT replay_managed_timer_events_pkey PRIMARY KEY (timer_event_id);

--
-- Name: replay_runs replay_runs_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_runs
    ADD CONSTRAINT replay_runs_pkey PRIMARY KEY (replay_run_id);

--
-- Name: replay_telemetry_samples replay_telemetry_samples_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_telemetry_samples
    ADD CONSTRAINT replay_telemetry_samples_pkey PRIMARY KEY (sample_id);

--
-- Name: semantic_runtime_heads semantic_runtime_heads_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.semantic_runtime_heads
    ADD CONSTRAINT semantic_runtime_heads_pkey PRIMARY KEY (organization_scope_id, mission_id, partition_id);

--
-- Name: semantic_runtime_snapshots semantic_runtime_snapshots_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.semantic_runtime_snapshots
    ADD CONSTRAINT semantic_runtime_snapshots_pkey PRIMARY KEY (organization_scope_id, mission_id, partition_id);

--
-- Name: transport_action_requests transport_action_requests_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.transport_action_requests
    ADD CONSTRAINT transport_action_requests_pkey PRIMARY KEY (action_request_id);

--
-- Name: transport_capability_records transport_capability_records_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.transport_capability_records
    ADD CONSTRAINT transport_capability_records_pkey PRIMARY KEY (transport_record_id);

--
-- Name: transport_timer_events transport_timer_events_pkey; Type: CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.transport_timer_events
    ADD CONSTRAINT transport_timer_events_pkey PRIMARY KEY (timer_event_id);

--
-- Name: combined_downlink_records_mission_id_realized_contact_id_observ; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX combined_downlink_records_mission_id_realized_contact_id_observ ON mission_runtime.combined_downlink_records USING btree (mission_id, realized_contact_id, observation_key);

--
-- Name: downlink_diagnostics_mission_id_realized_contact_id_observation; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX downlink_diagnostics_mission_id_realized_contact_id_observation ON mission_runtime.downlink_diagnostics USING btree (mission_id, realized_contact_id, observation_key);

--
-- Name: downlink_diagnostics_mission_id_realized_contact_id_path_id_ind; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX downlink_diagnostics_mission_id_realized_contact_id_path_id_ind ON mission_runtime.downlink_diagnostics USING btree (mission_id, realized_contact_id, path_id);

--
-- Name: downlink_observations_mission_id_realized_contact_id_observatio; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX downlink_observations_mission_id_realized_contact_id_observatio ON mission_runtime.downlink_observations USING btree (mission_id, realized_contact_id, observation_key);

--
-- Name: downlink_observations_mission_id_realized_contact_id_path_id_in; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX downlink_observations_mission_id_realized_contact_id_path_id_in ON mission_runtime.downlink_observations USING btree (mission_id, realized_contact_id, path_id);

--
-- Name: ingress_archive_evidence_entries_mission_id_realized_contact_id; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_mission_id_realized_contact_id ON mission_runtime.ingress_archive_evidence_entries USING btree (mission_id, realized_contact_id, receipt_time);

--
-- Name: ingress_archive_evidence_entries_mission_id_receipt_time_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_mission_id_receipt_time_index ON mission_runtime.ingress_archive_evidence_entries USING btree (mission_id, receipt_time);

--
-- Name: ingress_archive_evidence_entries_mission_id_source_ref_receipt_; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_mission_id_source_ref_receipt_ ON mission_runtime.ingress_archive_evidence_entries USING btree (mission_id, source_ref, receipt_time);

--
-- Name: ingress_archive_evidence_entries_mission_id_spacecraft_id_recei; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_mission_id_spacecraft_id_recei ON mission_runtime.ingress_archive_evidence_entries USING btree (mission_id, spacecraft_id, receipt_time);

--
-- Name: ingress_archive_evidence_entries_object_key_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_object_key_index ON mission_runtime.ingress_archive_evidence_entries USING btree (object_key);

--
-- Name: ingress_archive_evidence_entries_receipt_time_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_receipt_time_index ON mission_runtime.ingress_archive_evidence_entries USING brin (receipt_time);

--
-- Name: ingress_archive_evidence_entries_segment_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX ingress_archive_evidence_entries_segment_id_index ON mission_runtime.ingress_archive_evidence_entries USING btree (segment_id);

--
-- Name: ingress_raw_evidence_mission_id_receipt_time_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX ingress_raw_evidence_mission_id_receipt_time_index ON mission_runtime.ingress_raw_evidence USING btree (mission_id, receipt_time);

--
-- Name: ingress_raw_evidence_source_endpoint_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX ingress_raw_evidence_source_endpoint_idx ON mission_runtime.ingress_raw_evidence USING btree (mission_id, source_endpoint_ref);

--
-- Name: managed_action_requests_evidence_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX managed_action_requests_evidence_id_index ON mission_runtime.managed_action_requests USING btree (evidence_id);

--
-- Name: managed_action_requests_mission_id_capability_instance_id_reque; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX managed_action_requests_mission_id_capability_instance_id_reque ON mission_runtime.managed_action_requests USING btree (mission_id, capability_instance_id, requested_at);

--
-- Name: managed_action_requests_packet_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX managed_action_requests_packet_id_index ON mission_runtime.managed_action_requests USING btree (packet_id);

--
-- Name: managed_capability_records_evidence_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX managed_capability_records_evidence_id_index ON mission_runtime.managed_capability_records USING btree (evidence_id);

--
-- Name: managed_capability_records_mission_id_capability_instance_id_re; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX managed_capability_records_mission_id_capability_instance_id_re ON mission_runtime.managed_capability_records USING btree (mission_id, capability_instance_id, recorded_at);

--
-- Name: managed_capability_records_packet_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX managed_capability_records_packet_id_index ON mission_runtime.managed_capability_records USING btree (packet_id);

--
-- Name: managed_timer_events_evidence_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX managed_timer_events_evidence_id_index ON mission_runtime.managed_timer_events USING btree (evidence_id);

--
-- Name: managed_timer_events_mission_id_capability_instance_id_occurred; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX managed_timer_events_mission_id_capability_instance_id_occurred ON mission_runtime.managed_timer_events USING btree (mission_id, capability_instance_id, occurred_at);

--
-- Name: managed_timer_events_packet_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX managed_timer_events_packet_id_index ON mission_runtime.managed_timer_events USING btree (packet_id);

--
-- Name: partition_stream_keys_stream_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE UNIQUE INDEX partition_stream_keys_stream_idx ON mission_runtime.partition_stream_keys USING btree (mission_id, partition_id, stream_key);

--
-- Name: protocol_anomalies_anomaly_kind_protocol_family_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_anomalies_anomaly_kind_protocol_family_index ON mission_runtime.protocol_anomalies USING btree (anomaly_kind, protocol_family);

--
-- Name: protocol_anomalies_mission_id_evidence_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_anomalies_mission_id_evidence_id_index ON mission_runtime.protocol_anomalies USING btree (mission_id, evidence_id);

--
-- Name: protocol_anomalies_mission_recorded_at_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_anomalies_mission_recorded_at_idx ON mission_runtime.protocol_anomalies USING btree (organization_id, mission_id, recorded_at DESC, anomaly_id DESC);

--
-- Name: protocol_anomalies_organization_id_mission_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_anomalies_organization_id_mission_id_index ON mission_runtime.protocol_anomalies USING btree (organization_id, mission_id);

--
-- Name: protocol_anomalies_recorded_at_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_anomalies_recorded_at_idx ON mission_runtime.protocol_anomalies USING btree (recorded_at, anomaly_id);

--
-- Name: protocol_anomalies_source_endpoint_ref_protocol_family_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_anomalies_source_endpoint_ref_protocol_family_index ON mission_runtime.protocol_anomalies USING btree (source_endpoint_ref, protocol_family);

--
-- Name: protocol_archive_quarantine_expiry_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_archive_quarantine_expiry_idx ON mission_runtime.protocol_archive_quarantine USING btree (COALESCE(receipt_time, first_seen_at));

--
-- Name: protocol_archive_quarantine_item_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_archive_quarantine_item_idx ON mission_runtime.protocol_archive_quarantine USING btree (mission_id, realized_contact_id, error_code);

--
-- Name: protocol_archive_quarantine_record_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE UNIQUE INDEX protocol_archive_quarantine_record_idx ON mission_runtime.protocol_archive_quarantine USING btree (mission_id, record_kind, record_id);

--
-- Name: protocol_archive_quarantine_resolved_at_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_archive_quarantine_resolved_at_idx ON mission_runtime.protocol_archive_quarantine_resolutions USING btree (resolved_at);

--
-- Name: protocol_archive_quarantine_resolved_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_archive_quarantine_resolved_idx ON mission_runtime.protocol_archive_quarantine_resolutions USING btree (mission_id, resolved_at);

--
-- Name: protocol_archive_record_identities_segment_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_archive_record_identities_segment_id_index ON mission_runtime.protocol_archive_record_identities USING btree (segment_id);

--
-- Name: protocol_archive_segments_archive_backend_mission_id_first_rece; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_archive_segments_archive_backend_mission_id_first_rece ON mission_runtime.protocol_archive_segments USING btree (archive_backend, mission_id, first_receipt_time, last_receipt_time);

--
-- Name: protocol_archive_segments_evidence_ids_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_archive_segments_evidence_ids_index ON mission_runtime.protocol_archive_segments USING gin (evidence_ids);

--
-- Name: protocol_archive_segments_last_receipt_brin; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_archive_segments_last_receipt_brin ON mission_runtime.protocol_archive_segments USING brin (last_receipt_time);

--
-- Name: protocol_archive_segments_object_key_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE UNIQUE INDEX protocol_archive_segments_object_key_index ON mission_runtime.protocol_archive_segments USING btree (object_key);

--
-- Name: protocol_packet_records_mission_id_apid_sequence_count_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_packet_records_mission_id_apid_sequence_count_index ON mission_runtime.protocol_packet_records USING btree (mission_id, apid, sequence_count);

--
-- Name: protocol_packet_records_mission_id_receipt_time_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_packet_records_mission_id_receipt_time_index ON mission_runtime.protocol_packet_records USING btree (mission_id, receipt_time);

--
-- Name: protocol_packet_records_source_endpoint_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_packet_records_source_endpoint_idx ON mission_runtime.protocol_packet_records USING btree (mission_id, source_endpoint_ref);

--
-- Name: protocol_transfer_frame_records_mission_id_evidence_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_transfer_frame_records_mission_id_evidence_id_index ON mission_runtime.protocol_transfer_frame_records USING btree (mission_id, evidence_id);

--
-- Name: protocol_transfer_frame_records_organization_id_mission_id_inde; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_transfer_frame_records_organization_id_mission_id_inde ON mission_runtime.protocol_transfer_frame_records USING btree (organization_id, mission_id);

--
-- Name: protocol_transfer_frame_records_scid_vcid_frame_seq_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_transfer_frame_records_scid_vcid_frame_seq_index ON mission_runtime.protocol_transfer_frame_records USING btree (scid, vcid, frame_seq);

--
-- Name: protocol_transfer_frame_records_source_endpoint_ref_protocol_fa; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX protocol_transfer_frame_records_source_endpoint_ref_protocol_fa ON mission_runtime.protocol_transfer_frame_records USING btree (source_endpoint_ref, protocol_family);

--
-- Name: replay_dispatch_decisions_replay_run_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX replay_dispatch_decisions_replay_run_id_index ON mission_runtime.replay_dispatch_decisions USING btree (replay_run_id);

--
-- Name: replay_dispatch_work_items_dispatch_decision_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX replay_dispatch_work_items_dispatch_decision_id_index ON mission_runtime.replay_dispatch_work_items USING btree (dispatch_decision_id);

--
-- Name: replay_managed_action_requests_replay_run_id_capability_instanc; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX replay_managed_action_requests_replay_run_id_capability_instanc ON mission_runtime.replay_managed_action_requests USING btree (replay_run_id, capability_instance_id);

--
-- Name: replay_managed_action_requests_replay_run_id_requested_at_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX replay_managed_action_requests_replay_run_id_requested_at_index ON mission_runtime.replay_managed_action_requests USING btree (replay_run_id, requested_at);

--
-- Name: replay_managed_capability_records_replay_run_id_capability_inst; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX replay_managed_capability_records_replay_run_id_capability_inst ON mission_runtime.replay_managed_capability_records USING btree (replay_run_id, capability_instance_id);

--
-- Name: replay_managed_capability_records_replay_run_id_recorded_at_ind; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX replay_managed_capability_records_replay_run_id_recorded_at_ind ON mission_runtime.replay_managed_capability_records USING btree (replay_run_id, recorded_at);

--
-- Name: replay_managed_timer_events_replay_run_id_capability_instance_i; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX replay_managed_timer_events_replay_run_id_capability_instance_i ON mission_runtime.replay_managed_timer_events USING btree (replay_run_id, capability_instance_id);

--
-- Name: replay_managed_timer_events_replay_run_id_occurred_at_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX replay_managed_timer_events_replay_run_id_occurred_at_index ON mission_runtime.replay_managed_timer_events USING btree (replay_run_id, occurred_at);

--
-- Name: replay_runs_mission_id_inserted_at_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX replay_runs_mission_id_inserted_at_index ON mission_runtime.replay_runs USING btree (mission_id, inserted_at);

--
-- Name: replay_telemetry_samples_replay_run_id_point_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX replay_telemetry_samples_replay_run_id_point_id_index ON mission_runtime.replay_telemetry_samples USING btree (replay_run_id, point_id);

--
-- Name: transport_action_requests_mission_id_capability_instance_id_ind; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX transport_action_requests_mission_id_capability_instance_id_ind ON mission_runtime.transport_action_requests USING btree (mission_id, capability_instance_id);

--
-- Name: transport_action_requests_mission_id_command_release_attempt_id; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX transport_action_requests_mission_id_command_release_attempt_id ON mission_runtime.transport_action_requests USING btree (mission_id, command_release_attempt_id);

--
-- Name: transport_action_requests_mission_id_command_request_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX transport_action_requests_mission_id_command_request_id_index ON mission_runtime.transport_action_requests USING btree (mission_id, command_request_id);

--
-- Name: transport_action_requests_mission_id_realized_contact_id_path_i; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX transport_action_requests_mission_id_realized_contact_id_path_i ON mission_runtime.transport_action_requests USING btree (mission_id, realized_contact_id, path_id);

--
-- Name: transport_capability_records_mission_id_capability_instance_id_; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX transport_capability_records_mission_id_capability_instance_id_ ON mission_runtime.transport_capability_records USING btree (mission_id, capability_instance_id);

--
-- Name: transport_capability_records_mission_id_realized_contact_id_pat; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX transport_capability_records_mission_id_realized_contact_id_pat ON mission_runtime.transport_capability_records USING btree (mission_id, realized_contact_id, path_id);

--
-- Name: transport_protocol_checkpoint_order_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX transport_protocol_checkpoint_order_idx ON mission_runtime.transport_capability_records USING btree (((metadata ->> 'resource_id'::text)), (((metadata ->> 'checkpoint_revision'::text))::bigint)) WHERE ((event_kind)::text = 'protocol_checkpoint'::text);

--
-- Name: transport_protocol_checkpoint_revision_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE UNIQUE INDEX transport_protocol_checkpoint_revision_idx ON mission_runtime.transport_capability_records USING btree (((metadata ->> 'resource_id'::text)), ((metadata ->> 'checkpoint_revision'::text))) WHERE ((event_kind)::text = 'protocol_checkpoint'::text);

--
-- Name: transport_send_recovery_operation_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE UNIQUE INDEX transport_send_recovery_operation_idx ON mission_runtime.transport_action_requests USING btree (((metadata ->> 'resource_id'::text)), ((metadata ->> 'recovery_operation_id'::text))) WHERE (((action_kind)::text = 'provider_send_prepared'::text) AND ((metadata ->> 'recovery_operation_id'::text) IS NOT NULL));

--
-- Name: transport_send_resource_status_idx; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX transport_send_resource_status_idx ON mission_runtime.transport_action_requests USING btree (((metadata ->> 'resource_id'::text)), ((metadata ->> 'send_status'::text))) WHERE ((action_kind)::text = 'provider_send_prepared'::text);

--
-- Name: transport_timer_events_mission_id_capability_instance_id_index; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX transport_timer_events_mission_id_capability_instance_id_index ON mission_runtime.transport_timer_events USING btree (mission_id, capability_instance_id);

--
-- Name: transport_timer_events_mission_id_realized_contact_id_path_id_i; Type: INDEX; Schema: mission_runtime; Owner: -
--

CREATE INDEX transport_timer_events_mission_id_realized_contact_id_path_id_i ON mission_runtime.transport_timer_events USING btree (mission_id, realized_contact_id, path_id);

--
-- Name: combined_downlink_records sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.combined_downlink_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: downlink_diagnostics sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.downlink_diagnostics FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: downlink_observations sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.downlink_observations FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: ingress_raw_evidence sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.ingress_raw_evidence FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: managed_action_requests sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.managed_action_requests FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: managed_capability_records sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.managed_capability_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: managed_timer_events sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.managed_timer_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: protocol_anomalies sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.protocol_anomalies FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: protocol_packet_records sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.protocol_packet_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: protocol_transfer_frame_records sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.protocol_transfer_frame_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: replay_managed_action_requests sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.replay_managed_action_requests FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: replay_managed_capability_records sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.replay_managed_capability_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: replay_managed_timer_events sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.replay_managed_timer_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: replay_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.replay_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: replay_telemetry_samples sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.replay_telemetry_samples FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: transport_action_requests sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.transport_action_requests FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: transport_capability_records sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.transport_capability_records FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: transport_timer_events sync_organization_id_from_mission; Type: TRIGGER; Schema: mission_runtime; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON mission_runtime.transport_timer_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: combined_downlink_records combined_downlink_records_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.combined_downlink_records
    ADD CONSTRAINT combined_downlink_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: downlink_diagnostics downlink_diagnostics_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.downlink_diagnostics
    ADD CONSTRAINT downlink_diagnostics_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: downlink_observations downlink_observations_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.downlink_observations
    ADD CONSTRAINT downlink_observations_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: ingress_raw_evidence ingress_raw_evidence_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.ingress_raw_evidence
    ADD CONSTRAINT ingress_raw_evidence_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: managed_action_requests managed_action_requests_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.managed_action_requests
    ADD CONSTRAINT managed_action_requests_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: managed_capability_records managed_capability_records_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.managed_capability_records
    ADD CONSTRAINT managed_capability_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: managed_timer_events managed_timer_events_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.managed_timer_events
    ADD CONSTRAINT managed_timer_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: protocol_anomalies protocol_anomalies_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_anomalies
    ADD CONSTRAINT protocol_anomalies_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: protocol_archive_record_identities protocol_archive_record_identities_segment_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_archive_record_identities
    ADD CONSTRAINT protocol_archive_record_identities_segment_id_fkey FOREIGN KEY (segment_id) REFERENCES mission_runtime.protocol_archive_segments(id) ON DELETE CASCADE;

--
-- Name: protocol_packet_records protocol_packet_records_evidence_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_packet_records
    ADD CONSTRAINT protocol_packet_records_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES mission_runtime.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: protocol_packet_records protocol_packet_records_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_packet_records
    ADD CONSTRAINT protocol_packet_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: protocol_transfer_frame_records protocol_transfer_frame_records_evidence_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_transfer_frame_records
    ADD CONSTRAINT protocol_transfer_frame_records_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES mission_runtime.ingress_raw_evidence(evidence_id);

--
-- Name: protocol_transfer_frame_records protocol_transfer_frame_records_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.protocol_transfer_frame_records
    ADD CONSTRAINT protocol_transfer_frame_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_dispatch_decisions replay_dispatch_decisions_evidence_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_dispatch_decisions
    ADD CONSTRAINT replay_dispatch_decisions_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES mission_runtime.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: replay_dispatch_decisions replay_dispatch_decisions_replay_run_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_dispatch_decisions
    ADD CONSTRAINT replay_dispatch_decisions_replay_run_id_fkey FOREIGN KEY (replay_run_id) REFERENCES mission_runtime.replay_runs(replay_run_id) ON DELETE CASCADE;

--
-- Name: replay_dispatch_work_items replay_dispatch_work_items_dispatch_decision_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_dispatch_work_items
    ADD CONSTRAINT replay_dispatch_work_items_dispatch_decision_id_fkey FOREIGN KEY (dispatch_decision_id) REFERENCES mission_runtime.replay_dispatch_decisions(dispatch_decision_id) ON DELETE CASCADE;

--
-- Name: replay_managed_action_requests replay_managed_action_requests_evidence_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_action_requests
    ADD CONSTRAINT replay_managed_action_requests_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES mission_runtime.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: replay_managed_action_requests replay_managed_action_requests_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_action_requests
    ADD CONSTRAINT replay_managed_action_requests_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_managed_action_requests replay_managed_action_requests_replay_run_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_action_requests
    ADD CONSTRAINT replay_managed_action_requests_replay_run_id_fkey FOREIGN KEY (replay_run_id) REFERENCES mission_runtime.replay_runs(replay_run_id) ON DELETE CASCADE;

--
-- Name: replay_managed_capability_records replay_managed_capability_records_evidence_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_capability_records
    ADD CONSTRAINT replay_managed_capability_records_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES mission_runtime.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: replay_managed_capability_records replay_managed_capability_records_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_capability_records
    ADD CONSTRAINT replay_managed_capability_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_managed_capability_records replay_managed_capability_records_replay_run_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_capability_records
    ADD CONSTRAINT replay_managed_capability_records_replay_run_id_fkey FOREIGN KEY (replay_run_id) REFERENCES mission_runtime.replay_runs(replay_run_id) ON DELETE CASCADE;

--
-- Name: replay_managed_timer_events replay_managed_timer_events_evidence_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_timer_events
    ADD CONSTRAINT replay_managed_timer_events_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES mission_runtime.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: replay_managed_timer_events replay_managed_timer_events_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_timer_events
    ADD CONSTRAINT replay_managed_timer_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_managed_timer_events replay_managed_timer_events_replay_run_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_managed_timer_events
    ADD CONSTRAINT replay_managed_timer_events_replay_run_id_fkey FOREIGN KEY (replay_run_id) REFERENCES mission_runtime.replay_runs(replay_run_id) ON DELETE CASCADE;

--
-- Name: replay_runs replay_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_runs
    ADD CONSTRAINT replay_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_telemetry_samples replay_telemetry_samples_evidence_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_telemetry_samples
    ADD CONSTRAINT replay_telemetry_samples_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES mission_runtime.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: replay_telemetry_samples replay_telemetry_samples_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_telemetry_samples
    ADD CONSTRAINT replay_telemetry_samples_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: replay_telemetry_samples replay_telemetry_samples_replay_run_id_fkey; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.replay_telemetry_samples
    ADD CONSTRAINT replay_telemetry_samples_replay_run_id_fkey FOREIGN KEY (replay_run_id) REFERENCES mission_runtime.replay_runs(replay_run_id) ON DELETE CASCADE;

--
-- Name: transport_action_requests transport_action_requests_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.transport_action_requests
    ADD CONSTRAINT transport_action_requests_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: transport_capability_records transport_capability_records_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.transport_capability_records
    ADD CONSTRAINT transport_capability_records_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: transport_timer_events transport_timer_events_org_mission_fk; Type: FK CONSTRAINT; Schema: mission_runtime; Owner: -
--

ALTER TABLE ONLY mission_runtime.transport_timer_events
    ADD CONSTRAINT transport_timer_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- PostgreSQL database dump complete
--


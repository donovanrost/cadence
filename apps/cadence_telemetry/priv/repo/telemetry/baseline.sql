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
-- Name: telemetry; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA telemetry;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: active_limit_definitions; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.active_limit_definitions (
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
-- Name: alarm_episode_events; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.alarm_episode_events (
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
-- Name: alarm_episodes; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.alarm_episodes (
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
-- Name: application_packet_binding_configurations; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.application_packet_binding_configurations (
    packet_binding_configuration_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    application_installation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    application_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    application_version integer NOT NULL,
    capability_family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    input_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    input_version integer NOT NULL,
    configuration_version integer DEFAULT 1 NOT NULL,
    enabled boolean DEFAULT true NOT NULL,
    applied_binding_set_id character varying(255) COLLATE pg_catalog."C",
    applied_binding_set_version integer,
    applied_at timestamp without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT application_packet_binding_configurations_versions_check CHECK (((application_version > 0) AND (input_version > 0) AND (configuration_version > 0)))
);

--
-- Name: application_packet_binding_resources; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.application_packet_binding_resources (
    packet_binding_resource_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_binding_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    resource_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    resource_kind character varying(255) NOT NULL,
    path character varying(255),
    data_type character varying(255),
    offset_bits integer,
    size_bits integer,
    role character varying(255) NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT application_packet_resources_kind_check CHECK ((resource_kind IN ('whole_packet', 'field', 'binary_region'))),
    CONSTRAINT application_packet_resources_role_check CHECK ((role IN ('primary', 'context')))
);

--
-- Name: application_packet_bindings; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.application_packet_bindings (
    packet_binding_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_binding_configuration_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255),
    catalog_revision_id character varying(255) COLLATE pg_catalog."C",
    mission_model_revision_id character varying(255) COLLATE pg_catalog."C",
    packet_id character varying(255) COLLATE pg_catalog."C",
    packet_model_content_sha256 character varying(255),
    packet_name character varying(255) NOT NULL,
    apid integer NOT NULL,
    selector jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT application_packet_bindings_apid_check CHECK (((apid >= 0) AND (apid <= 2047)))
);

--
-- Name: derived_telemetry_evaluation_runs; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.derived_telemetry_evaluation_runs (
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
-- Name: derived_telemetry_latest_value_rebuild_runs; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.derived_telemetry_latest_value_rebuild_runs (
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
-- Name: derived_telemetry_latest_values; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.derived_telemetry_latest_values (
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
-- Name: derived_telemetry_latest_values_id_seq; Type: SEQUENCE; Schema: telemetry; Owner: -
--

CREATE SEQUENCE telemetry.derived_telemetry_latest_values_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: derived_telemetry_latest_values_id_seq; Type: SEQUENCE OWNED BY; Schema: telemetry; Owner: -
--

ALTER SEQUENCE telemetry.derived_telemetry_latest_values_id_seq OWNED BY telemetry.derived_telemetry_latest_values.id;

--
-- Name: derived_telemetry_samples; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.derived_telemetry_samples (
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
-- Name: governed_limit_definitions; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.governed_limit_definitions (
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
-- Name: governed_limit_definitions_id_seq; Type: SEQUENCE; Schema: telemetry; Owner: -
--

CREATE SEQUENCE telemetry.governed_limit_definitions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_limit_definitions_id_seq; Type: SEQUENCE OWNED BY; Schema: telemetry; Owner: -
--

ALTER SEQUENCE telemetry.governed_limit_definitions_id_seq OWNED BY telemetry.governed_limit_definitions.id;

--
-- Name: limit_definition_lifecycle_events; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.limit_definition_lifecycle_events (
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
-- Name: semantic_alarm_acknowledgements; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.semantic_alarm_acknowledgements (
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
-- Name: semantic_alarm_transitions; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.semantic_alarm_transitions (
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
-- Name: semantic_fleet_alarm_summaries; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.semantic_fleet_alarm_summaries (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    worst_rank smallint NOT NULL,
    active integer NOT NULL,
    last_received_at timestamp without time zone NOT NULL,
    worst_state_id bigint NOT NULL
);

--
-- Name: semantic_latest_alarm_states; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.semantic_latest_alarm_states (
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
-- Name: semantic_latest_alarm_states_id_seq; Type: SEQUENCE; Schema: telemetry; Owner: -
--

CREATE SEQUENCE telemetry.semantic_latest_alarm_states_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: semantic_latest_alarm_states_id_seq; Type: SEQUENCE OWNED BY; Schema: telemetry; Owner: -
--

ALTER SEQUENCE telemetry.semantic_latest_alarm_states_id_seq OWNED BY telemetry.semantic_latest_alarm_states.id;

--
-- Name: semantic_live_policies; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.semantic_live_policies (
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
-- Name: semantic_monitoring_evaluations; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.semantic_monitoring_evaluations (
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
-- Name: telemetry_fleet_limit_summaries; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.telemetry_fleet_limit_summaries (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    worst_rank smallint NOT NULL,
    violating integer NOT NULL,
    last_received_at timestamp without time zone,
    worst_state_id bigint
);

--
-- Name: telemetry_latest_limit_state_rebuild_runs; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.telemetry_latest_limit_state_rebuild_runs (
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
-- Name: telemetry_latest_limit_states; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.telemetry_latest_limit_states (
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
-- Name: telemetry_latest_limit_states_id_seq; Type: SEQUENCE; Schema: telemetry; Owner: -
--

CREATE SEQUENCE telemetry.telemetry_latest_limit_states_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: telemetry_latest_limit_states_id_seq; Type: SEQUENCE OWNED BY; Schema: telemetry; Owner: -
--

ALTER SEQUENCE telemetry.telemetry_latest_limit_states_id_seq OWNED BY telemetry.telemetry_latest_limit_states.id;

--
-- Name: telemetry_latest_value_rebuild_runs; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.telemetry_latest_value_rebuild_runs (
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
-- Name: telemetry_latest_values; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.telemetry_latest_values (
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
-- Name: telemetry_latest_values_id_seq; Type: SEQUENCE; Schema: telemetry; Owner: -
--

CREATE SEQUENCE telemetry.telemetry_latest_values_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: telemetry_latest_values_id_seq; Type: SEQUENCE OWNED BY; Schema: telemetry; Owner: -
--

ALTER SEQUENCE telemetry.telemetry_latest_values_id_seq OWNED BY telemetry.telemetry_latest_values.id;

--
-- Name: telemetry_limit_evaluation_runs; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.telemetry_limit_evaluation_runs (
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
-- Name: telemetry_limit_events; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.telemetry_limit_events (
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
-- Name: telemetry_observation_identity_decision_events; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.telemetry_observation_identity_decision_events (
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
-- Name: telemetry_observation_identity_states; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.telemetry_observation_identity_states (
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
-- Name: telemetry_samples; Type: TABLE; Schema: telemetry; Owner: -
--

CREATE TABLE telemetry.telemetry_samples (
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
-- Name: derived_telemetry_latest_values id; Type: DEFAULT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.derived_telemetry_latest_values ALTER COLUMN id SET DEFAULT nextval('telemetry.derived_telemetry_latest_values_id_seq'::regclass);

--
-- Name: governed_limit_definitions id; Type: DEFAULT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.governed_limit_definitions ALTER COLUMN id SET DEFAULT nextval('telemetry.governed_limit_definitions_id_seq'::regclass);

--
-- Name: semantic_latest_alarm_states id; Type: DEFAULT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_latest_alarm_states ALTER COLUMN id SET DEFAULT nextval('telemetry.semantic_latest_alarm_states_id_seq'::regclass);

--
-- Name: telemetry_latest_limit_states id; Type: DEFAULT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_limit_states ALTER COLUMN id SET DEFAULT nextval('telemetry.telemetry_latest_limit_states_id_seq'::regclass);

--
-- Name: telemetry_latest_values id; Type: DEFAULT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_values ALTER COLUMN id SET DEFAULT nextval('telemetry.telemetry_latest_values_id_seq'::regclass);

--
-- Name: active_limit_definitions active_limit_definitions_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.active_limit_definitions
    ADD CONSTRAINT active_limit_definitions_pkey PRIMARY KEY (definition_activation_key);

--
-- Name: alarm_episode_events alarm_episode_events_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.alarm_episode_events
    ADD CONSTRAINT alarm_episode_events_pkey PRIMARY KEY (event_id);

--
-- Name: alarm_episodes alarm_episodes_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.alarm_episodes
    ADD CONSTRAINT alarm_episodes_pkey PRIMARY KEY (episode_id);

--
-- Name: application_packet_binding_configurations application_packet_binding_configurations_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.application_packet_binding_configurations
    ADD CONSTRAINT application_packet_binding_configurations_pkey PRIMARY KEY (packet_binding_configuration_id);

--
-- Name: application_packet_binding_resources application_packet_binding_resources_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.application_packet_binding_resources
    ADD CONSTRAINT application_packet_binding_resources_pkey PRIMARY KEY (packet_binding_resource_id);

--
-- Name: application_packet_bindings application_packet_bindings_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.application_packet_bindings
    ADD CONSTRAINT application_packet_bindings_pkey PRIMARY KEY (packet_binding_id);

--
-- Name: derived_telemetry_evaluation_runs derived_telemetry_evaluation_runs_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.derived_telemetry_evaluation_runs
    ADD CONSTRAINT derived_telemetry_evaluation_runs_pkey PRIMARY KEY (derived_run_id);

--
-- Name: derived_telemetry_latest_value_rebuild_runs derived_telemetry_latest_value_rebuild_runs_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.derived_telemetry_latest_value_rebuild_runs
    ADD CONSTRAINT derived_telemetry_latest_value_rebuild_runs_pkey PRIMARY KEY (rebuild_run_id);

--
-- Name: derived_telemetry_latest_values derived_telemetry_latest_values_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.derived_telemetry_latest_values
    ADD CONSTRAINT derived_telemetry_latest_values_pkey PRIMARY KEY (id);

--
-- Name: derived_telemetry_samples derived_telemetry_samples_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.derived_telemetry_samples
    ADD CONSTRAINT derived_telemetry_samples_pkey PRIMARY KEY (derived_sample_id);

--
-- Name: governed_limit_definitions governed_limit_definitions_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.governed_limit_definitions
    ADD CONSTRAINT governed_limit_definitions_pkey PRIMARY KEY (id);

--
-- Name: limit_definition_lifecycle_events limit_definition_lifecycle_events_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.limit_definition_lifecycle_events
    ADD CONSTRAINT limit_definition_lifecycle_events_pkey PRIMARY KEY (limit_definition_lifecycle_event_id);

--
-- Name: semantic_alarm_acknowledgements semantic_alarm_acknowledgements_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_alarm_acknowledgements
    ADD CONSTRAINT semantic_alarm_acknowledgements_pkey PRIMARY KEY (acknowledgement_id);

--
-- Name: semantic_alarm_transitions semantic_alarm_transitions_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_alarm_transitions
    ADD CONSTRAINT semantic_alarm_transitions_pkey PRIMARY KEY (transition_id);

--
-- Name: semantic_fleet_alarm_summaries semantic_fleet_alarm_summaries_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_fleet_alarm_summaries
    ADD CONSTRAINT semantic_fleet_alarm_summaries_pkey PRIMARY KEY (organization_id, mission_id, spacecraft_id);

--
-- Name: semantic_latest_alarm_states semantic_latest_alarm_states_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_latest_alarm_states
    ADD CONSTRAINT semantic_latest_alarm_states_pkey PRIMARY KEY (id);

--
-- Name: semantic_live_policies semantic_live_policies_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_live_policies
    ADD CONSTRAINT semantic_live_policies_pkey PRIMARY KEY (organization_id, mission_id);

--
-- Name: semantic_monitoring_evaluations semantic_monitoring_evaluations_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_monitoring_evaluations
    ADD CONSTRAINT semantic_monitoring_evaluations_pkey PRIMARY KEY (evaluation_id);

--
-- Name: telemetry_fleet_limit_summaries telemetry_fleet_limit_summaries_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_fleet_limit_summaries
    ADD CONSTRAINT telemetry_fleet_limit_summaries_pkey PRIMARY KEY (organization_id, mission_id, spacecraft_id);

--
-- Name: telemetry_latest_limit_state_rebuild_runs telemetry_latest_limit_state_rebuild_runs_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_limit_state_rebuild_runs
    ADD CONSTRAINT telemetry_latest_limit_state_rebuild_runs_pkey PRIMARY KEY (rebuild_run_id);

--
-- Name: telemetry_latest_limit_states telemetry_latest_limit_states_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_limit_states
    ADD CONSTRAINT telemetry_latest_limit_states_pkey PRIMARY KEY (id);

--
-- Name: telemetry_latest_value_rebuild_runs telemetry_latest_value_rebuild_runs_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_value_rebuild_runs
    ADD CONSTRAINT telemetry_latest_value_rebuild_runs_pkey PRIMARY KEY (rebuild_run_id);

--
-- Name: telemetry_latest_values telemetry_latest_values_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_values
    ADD CONSTRAINT telemetry_latest_values_pkey PRIMARY KEY (id);

--
-- Name: telemetry_limit_evaluation_runs telemetry_limit_evaluation_runs_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_limit_evaluation_runs
    ADD CONSTRAINT telemetry_limit_evaluation_runs_pkey PRIMARY KEY (limit_run_id);

--
-- Name: telemetry_limit_events telemetry_limit_events_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_limit_events
    ADD CONSTRAINT telemetry_limit_events_pkey PRIMARY KEY (limit_event_id);

--
-- Name: telemetry_observation_identity_decision_events telemetry_observation_identity_decision_events_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_observation_identity_decision_events
    ADD CONSTRAINT telemetry_observation_identity_decision_events_pkey PRIMARY KEY (decision_event_id);

--
-- Name: telemetry_observation_identity_states telemetry_observation_identity_states_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_observation_identity_states
    ADD CONSTRAINT telemetry_observation_identity_states_pkey PRIMARY KEY (observation_identity_id);

--
-- Name: telemetry_samples telemetry_samples_pkey; Type: CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_samples
    ADD CONSTRAINT telemetry_samples_pkey PRIMARY KEY (sample_id);

--
-- Name: active_limit_definitions_definition_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX active_limit_definitions_definition_idx ON telemetry.active_limit_definitions USING btree (mission_id, limit_definition_id, limit_definition_version);

--
-- Name: active_limit_definitions_scope_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX active_limit_definitions_scope_idx ON telemetry.active_limit_definitions USING btree (organization_id, mission_id, point_id, limit_set_name);

--
-- Name: alarm_episode_events_episode_id_at_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX alarm_episode_events_episode_id_at_index ON telemetry.alarm_episode_events USING btree (episode_id, at);

--
-- Name: alarm_episode_events_latest_change_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX alarm_episode_events_latest_change_idx ON telemetry.alarm_episode_events USING btree (mission_id, at DESC, event_id DESC) WHERE ((kind)::text = ANY (ARRAY[('raised'::character varying)::text, ('escalated'::character varying)::text, ('deescalated'::character varying)::text, ('cleared'::character varying)::text]));

--
-- Name: alarm_episode_events_source_ref_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE UNIQUE INDEX alarm_episode_events_source_ref_idx ON telemetry.alarm_episode_events USING btree (mission_id, source_ref) WHERE (source_ref IS NOT NULL);

--
-- Name: alarm_episodes_mission_id_spacecraft_id_opened_at_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX alarm_episodes_mission_id_spacecraft_id_opened_at_index ON telemetry.alarm_episodes USING btree (mission_id, spacecraft_id, opened_at);

--
-- Name: alarm_episodes_mission_id_state_severity_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX alarm_episodes_mission_id_state_severity_index ON telemetry.alarm_episodes USING btree (mission_id, state, severity);

--
-- Name: alarm_episodes_one_active_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE UNIQUE INDEX alarm_episodes_one_active_idx ON telemetry.alarm_episodes USING btree (mission_id, spacecraft_scope_id, source, subject_key) WHERE ((state)::text = 'active'::text);

--
-- Name: application_packet_binding_configurations_input_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE UNIQUE INDEX application_packet_binding_configurations_input_idx ON telemetry.application_packet_binding_configurations USING btree (application_installation_id, input_id, input_version);

--
-- Name: application_packet_binding_configurations_mission_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX application_packet_binding_configurations_mission_idx ON telemetry.application_packet_binding_configurations USING btree (organization_id, mission_id);

--
-- Name: application_packet_binding_resources_identity_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE UNIQUE INDEX application_packet_binding_resources_identity_idx ON telemetry.application_packet_binding_resources USING btree (packet_binding_id, resource_id);

--
-- Name: application_packet_bindings_configuration_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX application_packet_bindings_configuration_idx ON telemetry.application_packet_bindings USING btree (packet_binding_configuration_id);

--
-- Name: derived_telemetry_evaluation_runs_mission_id_inserted_at_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX derived_telemetry_evaluation_runs_mission_id_inserted_at_index ON telemetry.derived_telemetry_evaluation_runs USING btree (mission_id, inserted_at);

--
-- Name: derived_telemetry_latest_value_rebuild_runs_mission_id_inserted; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX derived_telemetry_latest_value_rebuild_runs_mission_id_inserted ON telemetry.derived_telemetry_latest_value_rebuild_runs USING btree (mission_id, inserted_at);

--
-- Name: derived_telemetry_latest_values_mission_id_point_name_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX derived_telemetry_latest_values_mission_id_point_name_index ON telemetry.derived_telemetry_latest_values USING btree (mission_id, point_name);

--
-- Name: derived_telemetry_latest_values_scope_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE UNIQUE INDEX derived_telemetry_latest_values_scope_idx ON telemetry.derived_telemetry_latest_values USING btree (mission_id, spacecraft_scope_id, point_id);

--
-- Name: derived_telemetry_samples_mission_id_point_id_receipt_time_inde; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX derived_telemetry_samples_mission_id_point_id_receipt_time_inde ON telemetry.derived_telemetry_samples USING btree (mission_id, point_id, receipt_time);

--
-- Name: derived_telemetry_samples_mission_id_receipt_time_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX derived_telemetry_samples_mission_id_receipt_time_index ON telemetry.derived_telemetry_samples USING btree (mission_id, receipt_time);

--
-- Name: derived_telemetry_samples_trigger_sample_id_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX derived_telemetry_samples_trigger_sample_id_index ON telemetry.derived_telemetry_samples USING btree (trigger_sample_id);

--
-- Name: governed_limit_definitions_mission_id_point_id_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX governed_limit_definitions_mission_id_point_id_index ON telemetry.governed_limit_definitions USING btree (mission_id, point_id);

--
-- Name: governed_limit_definitions_scope_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE UNIQUE INDEX governed_limit_definitions_scope_idx ON telemetry.governed_limit_definitions USING btree (mission_id, limit_definition_id, version);

--
-- Name: limit_definition_lifecycle_events_definition_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX limit_definition_lifecycle_events_definition_idx ON telemetry.limit_definition_lifecycle_events USING btree (mission_id, limit_definition_id, limit_definition_version);

--
-- Name: limit_definition_lifecycle_events_scope_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX limit_definition_lifecycle_events_scope_idx ON telemetry.limit_definition_lifecycle_events USING btree (organization_id, mission_id, point_id, limit_set_name);

--
-- Name: semantic_alarm_acknowledgements_transition_id_acknowledged_at_i; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX semantic_alarm_acknowledgements_transition_id_acknowledged_at_i ON telemetry.semantic_alarm_acknowledgements USING btree (transition_id, acknowledged_at);

--
-- Name: semantic_alarm_transitions_mission_id_parameter_id_receipt_time; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX semantic_alarm_transitions_mission_id_parameter_id_receipt_time ON telemetry.semantic_alarm_transitions USING btree (mission_id, parameter_id, receipt_time);

--
-- Name: semantic_alarm_transitions_organization_id_mission_id_receipt_t; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX semantic_alarm_transitions_organization_id_mission_id_receipt_t ON telemetry.semantic_alarm_transitions USING btree (organization_id, mission_id, receipt_time);

--
-- Name: semantic_alarm_transitions_scope_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX semantic_alarm_transitions_scope_idx ON telemetry.semantic_alarm_transitions USING btree (organization_id, mission_id, transition_id);

--
-- Name: semantic_latest_alarm_states_active_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX semantic_latest_alarm_states_active_idx ON telemetry.semantic_latest_alarm_states USING btree (organization_id, mission_id, spacecraft_id, (
CASE
    WHEN ((effective_state)::text = ANY (ARRAY[('distress'::character varying)::text, ('critical'::character varying)::text, ('severe'::character varying)::text])) THEN 2
    ELSE 1
END) DESC, receipt_time DESC) WHERE (((effective_state)::text = ANY (ARRAY[('watch'::character varying)::text, ('warning'::character varying)::text, ('distress'::character varying)::text, ('critical'::character varying)::text, ('severe'::character varying)::text])) AND (spacecraft_id IS NOT NULL));

--
-- Name: semantic_latest_alarm_states_scope_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE UNIQUE INDEX semantic_latest_alarm_states_scope_idx ON telemetry.semantic_latest_alarm_states USING btree (mission_id, spacecraft_scope_id, parameter_id, policy_id);

--
-- Name: semantic_monitoring_evaluations_mission_id_parameter_id_receipt; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX semantic_monitoring_evaluations_mission_id_parameter_id_receipt ON telemetry.semantic_monitoring_evaluations USING btree (mission_id, parameter_id, receipt_time);

--
-- Name: semantic_monitoring_evaluations_organization_id_mission_id_rece; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX semantic_monitoring_evaluations_organization_id_mission_id_rece ON telemetry.semantic_monitoring_evaluations USING btree (organization_id, mission_id, receipt_time);

--
-- Name: semantic_monitoring_evaluations_policy_id_update_id_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE UNIQUE INDEX semantic_monitoring_evaluations_policy_id_update_id_index ON telemetry.semantic_monitoring_evaluations USING btree (policy_id, update_id);

--
-- Name: telemetry_identity_decision_events_identity_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_identity_decision_events_identity_idx ON telemetry.telemetry_observation_identity_decision_events USING btree (organization_id, mission_id, observation_identity_id, occurred_at);

--
-- Name: telemetry_identity_decision_events_replay_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_identity_decision_events_replay_idx ON telemetry.telemetry_observation_identity_decision_events USING btree (organization_id, mission_id, replay_run_id);

--
-- Name: telemetry_identity_decision_events_scope_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_identity_decision_events_scope_idx ON telemetry.telemetry_observation_identity_decision_events USING btree (organization_id, mission_id, occurred_at);

--
-- Name: telemetry_latest_limit_state_rebuild_runs_mission_id_inserted_a; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_latest_limit_state_rebuild_runs_mission_id_inserted_a ON telemetry.telemetry_latest_limit_state_rebuild_runs USING btree (mission_id, inserted_at);

--
-- Name: telemetry_latest_limit_states_active_order_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_latest_limit_states_active_order_idx ON telemetry.telemetry_latest_limit_states USING btree (mission_id, (
CASE normalized_state
    WHEN 'red'::text THEN 0
    WHEN 'yellow'::text THEN 1
    WHEN 'blue'::text THEN 2
    ELSE 3
END), receipt_time DESC, COALESCE(spacecraft_id, ''::character varying), point_id) WHERE violation;

--
-- Name: telemetry_latest_limit_states_mission_id_point_name_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_latest_limit_states_mission_id_point_name_index ON telemetry.telemetry_latest_limit_states USING btree (mission_id, point_name);

--
-- Name: telemetry_latest_limit_states_scope_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE UNIQUE INDEX telemetry_latest_limit_states_scope_idx ON telemetry.telemetry_latest_limit_states USING btree (mission_id, spacecraft_scope_id, point_id);

--
-- Name: telemetry_latest_value_rebuild_runs_mission_id_inserted_at_inde; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_latest_value_rebuild_runs_mission_id_inserted_at_inde ON telemetry.telemetry_latest_value_rebuild_runs USING btree (mission_id, inserted_at);

--
-- Name: telemetry_latest_values_mission_id_point_name_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_latest_values_mission_id_point_name_index ON telemetry.telemetry_latest_values USING btree (mission_id, point_name);

--
-- Name: telemetry_latest_values_scope_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE UNIQUE INDEX telemetry_latest_values_scope_idx ON telemetry.telemetry_latest_values USING btree (mission_id, spacecraft_scope_id, point_id, realm, data_source_id, binding_id);

--
-- Name: telemetry_latest_values_source_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_latest_values_source_idx ON telemetry.telemetry_latest_values USING btree (mission_id, realm, data_source_id, binding_id);

--
-- Name: telemetry_limit_evaluation_runs_mission_id_inserted_at_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_limit_evaluation_runs_mission_id_inserted_at_index ON telemetry.telemetry_limit_evaluation_runs USING btree (mission_id, inserted_at);

--
-- Name: telemetry_limit_events_crossing_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_limit_events_crossing_idx ON telemetry.telemetry_limit_events USING btree (mission_id, spacecraft_id, point_id, receipt_time DESC, limit_event_id DESC);

--
-- Name: telemetry_limit_events_mission_id_point_id_receipt_time_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_limit_events_mission_id_point_id_receipt_time_index ON telemetry.telemetry_limit_events USING btree (mission_id, point_id, receipt_time);

--
-- Name: telemetry_limit_events_mission_id_receipt_time_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_limit_events_mission_id_receipt_time_index ON telemetry.telemetry_limit_events USING btree (mission_id, receipt_time);

--
-- Name: telemetry_limit_events_mission_id_source_sample_type_sample_id_; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_limit_events_mission_id_source_sample_type_sample_id_ ON telemetry.telemetry_limit_events USING btree (mission_id, source_sample_type, sample_id);

--
-- Name: telemetry_observation_identity_states_replay_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_observation_identity_states_replay_idx ON telemetry.telemetry_observation_identity_states USING btree (organization_id, mission_id, replay_run_id);

--
-- Name: telemetry_observation_identity_states_scope_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_observation_identity_states_scope_idx ON telemetry.telemetry_observation_identity_states USING btree (mission_id, realm, observable_id);

--
-- Name: telemetry_observation_identity_states_validity_idx; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_observation_identity_states_validity_idx ON telemetry.telemetry_observation_identity_states USING btree (mission_id, validity_state);

--
-- Name: telemetry_samples_mission_id_receipt_time_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_samples_mission_id_receipt_time_index ON telemetry.telemetry_samples USING btree (mission_id, receipt_time);

--
-- Name: telemetry_samples_point_id_receipt_time_index; Type: INDEX; Schema: telemetry; Owner: -
--

CREATE INDEX telemetry_samples_point_id_receipt_time_index ON telemetry.telemetry_samples USING btree (point_id, receipt_time);

--
-- Name: alarm_episode_events sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.alarm_episode_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: alarm_episodes sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.alarm_episodes FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: derived_telemetry_evaluation_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.derived_telemetry_evaluation_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: derived_telemetry_latest_value_rebuild_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.derived_telemetry_latest_value_rebuild_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: derived_telemetry_latest_values sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.derived_telemetry_latest_values FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: derived_telemetry_samples sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.derived_telemetry_samples FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: governed_limit_definitions sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.governed_limit_definitions FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_latest_limit_state_rebuild_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.telemetry_latest_limit_state_rebuild_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_latest_limit_states sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.telemetry_latest_limit_states FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_latest_value_rebuild_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.telemetry_latest_value_rebuild_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_latest_values sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.telemetry_latest_values FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_limit_evaluation_runs sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.telemetry_limit_evaluation_runs FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_limit_events sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.telemetry_limit_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: telemetry_samples sync_organization_id_from_mission; Type: TRIGGER; Schema: telemetry; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON telemetry.telemetry_samples FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: alarm_episode_events alarm_episode_events_episode_id_fkey; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.alarm_episode_events
    ADD CONSTRAINT alarm_episode_events_episode_id_fkey FOREIGN KEY (episode_id) REFERENCES telemetry.alarm_episodes(episode_id) ON DELETE CASCADE;

--
-- Name: alarm_episode_events alarm_episode_events_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.alarm_episode_events
    ADD CONSTRAINT alarm_episode_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: alarm_episodes alarm_episodes_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.alarm_episodes
    ADD CONSTRAINT alarm_episodes_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: application_packet_binding_configurations application_packet_binding_configurations_installation_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.application_packet_binding_configurations
    ADD CONSTRAINT application_packet_binding_configurations_installation_fk FOREIGN KEY (application_installation_id) REFERENCES fleet.application_installations(application_installation_id) ON DELETE CASCADE;

--
-- Name: application_packet_binding_configurations application_packet_binding_configurations_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.application_packet_binding_configurations
    ADD CONSTRAINT application_packet_binding_configurations_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id) ON DELETE CASCADE;

--
-- Name: application_packet_binding_configurations application_packet_binding_configurations_spacecraft_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.application_packet_binding_configurations
    ADD CONSTRAINT application_packet_binding_configurations_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES fleet.mission_spacecraft(organization_id, mission_id, spacecraft_id) ON DELETE CASCADE;

--
-- Name: application_packet_binding_resources application_packet_binding_resources_binding_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.application_packet_binding_resources
    ADD CONSTRAINT application_packet_binding_resources_binding_fk FOREIGN KEY (packet_binding_id) REFERENCES telemetry.application_packet_bindings(packet_binding_id) ON DELETE CASCADE;

--
-- Name: application_packet_bindings application_packet_bindings_configuration_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.application_packet_bindings
    ADD CONSTRAINT application_packet_bindings_configuration_fk FOREIGN KEY (packet_binding_configuration_id) REFERENCES telemetry.application_packet_binding_configurations(packet_binding_configuration_id) ON DELETE CASCADE;

--
-- Name: derived_telemetry_evaluation_runs derived_telemetry_evaluation_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.derived_telemetry_evaluation_runs
    ADD CONSTRAINT derived_telemetry_evaluation_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: derived_telemetry_latest_value_rebuild_runs derived_telemetry_latest_value_rebuild_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.derived_telemetry_latest_value_rebuild_runs
    ADD CONSTRAINT derived_telemetry_latest_value_rebuild_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: derived_telemetry_latest_values derived_telemetry_latest_values_derived_sample_id_fkey; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.derived_telemetry_latest_values
    ADD CONSTRAINT derived_telemetry_latest_values_derived_sample_id_fkey FOREIGN KEY (derived_sample_id) REFERENCES telemetry.derived_telemetry_samples(derived_sample_id) ON DELETE CASCADE;

--
-- Name: derived_telemetry_latest_values derived_telemetry_latest_values_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.derived_telemetry_latest_values
    ADD CONSTRAINT derived_telemetry_latest_values_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: derived_telemetry_samples derived_telemetry_samples_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.derived_telemetry_samples
    ADD CONSTRAINT derived_telemetry_samples_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: derived_telemetry_samples derived_telemetry_samples_trigger_sample_id_fkey; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.derived_telemetry_samples
    ADD CONSTRAINT derived_telemetry_samples_trigger_sample_id_fkey FOREIGN KEY (trigger_sample_id) REFERENCES telemetry.telemetry_samples(sample_id) ON DELETE CASCADE;

--
-- Name: governed_limit_definitions governed_limit_definitions_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.governed_limit_definitions
    ADD CONSTRAINT governed_limit_definitions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: semantic_alarm_acknowledgements semantic_alarm_acknowledgements_transition_id_fkey; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_alarm_acknowledgements
    ADD CONSTRAINT semantic_alarm_acknowledgements_transition_id_fkey FOREIGN KEY (transition_id) REFERENCES telemetry.semantic_alarm_transitions(transition_id) ON DELETE RESTRICT;

--
-- Name: semantic_alarm_transitions semantic_alarm_transitions_evaluation_id_fkey; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_alarm_transitions
    ADD CONSTRAINT semantic_alarm_transitions_evaluation_id_fkey FOREIGN KEY (evaluation_id) REFERENCES telemetry.semantic_monitoring_evaluations(evaluation_id) ON DELETE CASCADE;

--
-- Name: semantic_fleet_alarm_summaries semantic_fleet_alarm_summaries_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_fleet_alarm_summaries
    ADD CONSTRAINT semantic_fleet_alarm_summaries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: semantic_live_policies semantic_live_policies_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_live_policies
    ADD CONSTRAINT semantic_live_policies_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: semantic_monitoring_evaluations semantic_monitoring_evaluations_mission_id_fkey; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.semantic_monitoring_evaluations
    ADD CONSTRAINT semantic_monitoring_evaluations_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: telemetry_fleet_limit_summaries telemetry_fleet_limit_summaries_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_fleet_limit_summaries
    ADD CONSTRAINT telemetry_fleet_limit_summaries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_latest_limit_state_rebuild_runs telemetry_latest_limit_state_rebuild_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_limit_state_rebuild_runs
    ADD CONSTRAINT telemetry_latest_limit_state_rebuild_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_latest_limit_states telemetry_latest_limit_states_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_limit_states
    ADD CONSTRAINT telemetry_latest_limit_states_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_latest_value_rebuild_runs telemetry_latest_value_rebuild_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_value_rebuild_runs
    ADD CONSTRAINT telemetry_latest_value_rebuild_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_latest_values telemetry_latest_values_evidence_id_fkey; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_values
    ADD CONSTRAINT telemetry_latest_values_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES mission_runtime.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: telemetry_latest_values telemetry_latest_values_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_values
    ADD CONSTRAINT telemetry_latest_values_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_latest_values telemetry_latest_values_packet_id_fkey; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_latest_values
    ADD CONSTRAINT telemetry_latest_values_packet_id_fkey FOREIGN KEY (packet_id) REFERENCES mission_runtime.protocol_packet_records(packet_id) ON DELETE CASCADE;

--
-- Name: telemetry_limit_evaluation_runs telemetry_limit_evaluation_runs_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_limit_evaluation_runs
    ADD CONSTRAINT telemetry_limit_evaluation_runs_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_limit_events telemetry_limit_events_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_limit_events
    ADD CONSTRAINT telemetry_limit_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_samples telemetry_samples_evidence_id_fkey; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_samples
    ADD CONSTRAINT telemetry_samples_evidence_id_fkey FOREIGN KEY (evidence_id) REFERENCES mission_runtime.ingress_raw_evidence(evidence_id) ON DELETE CASCADE;

--
-- Name: telemetry_samples telemetry_samples_org_mission_fk; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_samples
    ADD CONSTRAINT telemetry_samples_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: telemetry_samples telemetry_samples_packet_id_fkey; Type: FK CONSTRAINT; Schema: telemetry; Owner: -
--

ALTER TABLE ONLY telemetry.telemetry_samples
    ADD CONSTRAINT telemetry_samples_packet_id_fkey FOREIGN KEY (packet_id) REFERENCES mission_runtime.protocol_packet_records(packet_id) ON DELETE CASCADE;

--
-- PostgreSQL database dump complete
--


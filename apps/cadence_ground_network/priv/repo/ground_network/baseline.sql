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
-- Name: ground_network; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA ground_network;

--
-- Name: cadence_provider_delivery_terminal(); Type: FUNCTION; Schema: ground_network; Owner: -
--

CREATE FUNCTION ground_network.cadence_provider_delivery_terminal() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION 'provider delivery credential records cannot be removed or changed after revocation or retirement'
    USING ERRCODE = 'check_violation';
END;
$$;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: comms_routing_rule_events; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.comms_routing_rule_events (
    routing_rule_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    routing_rule_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    event_type character varying(255) NOT NULL,
    actor_id character varying(255) COLLATE pg_catalog."C",
    occurred_at timestamp without time zone NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL
);

--
-- Name: comms_routing_rules; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.comms_routing_rules (
    routing_rule_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    lifecycle_state character varying(255) NOT NULL,
    display_name character varying(255) NOT NULL,
    purpose_label character varying(255) NOT NULL,
    direction character varying(255) NOT NULL,
    transport_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    transport_version integer NOT NULL,
    provider_path_ref character varying(255),
    role character varying(255) NOT NULL,
    enabled boolean DEFAULT true NOT NULL,
    materialized_link_assignment_id character varying(255) COLLATE pg_catalog."C",
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    id bigint NOT NULL,
    origin character varying(255) DEFAULT 'spacecraft'::character varying NOT NULL,
    profile_rule_id character varying(255) COLLATE pg_catalog."C",
    spacecraft_type_id character varying(255) COLLATE pg_catalog."C",
    spacecraft_type_version integer,
    ground_station_id character varying(255) COLLATE pg_catalog."C",
    leg_direction character varying(255),
    CONSTRAINT comms_routing_rules_origin_check CHECK ((origin IN ('profile', 'spacecraft')))
);

--
-- Name: comms_routing_rules_id_seq; Type: SEQUENCE; Schema: ground_network; Owner: -
--

CREATE SEQUENCE ground_network.comms_routing_rules_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: comms_routing_rules_id_seq; Type: SEQUENCE OWNED BY; Schema: ground_network; Owner: -
--

ALTER SEQUENCE ground_network.comms_routing_rules_id_seq OWNED BY ground_network.comms_routing_rules.id;

--
-- Name: comms_transports; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.comms_transports (
    transport_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    display_name character varying(255) NOT NULL,
    transport_kind character varying(255) NOT NULL,
    direction_capability character varying(255) NOT NULL,
    adapter_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    configuration jsonb DEFAULT '{}'::jsonb NOT NULL,
    materialized_provider_profile_id character varying(255) COLLATE pg_catalog."C",
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    origin character varying(255) DEFAULT 'direct'::character varying NOT NULL,
    mission_provider_id character varying(255) COLLATE pg_catalog."C",
    mission_provider_version integer,
    service_profile_ref jsonb,
    delivery_profile_ref jsonb,
    provider_configuration_snapshot jsonb DEFAULT '{}'::jsonb NOT NULL,
    ground_station_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: contact_link_assignments; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.contact_link_assignments (
    link_assignment_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    lifecycle_state character varying(255) DEFAULT 'active'::character varying NOT NULL,
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255) NOT NULL,
    path_template_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    path_template_version integer DEFAULT 1 NOT NULL,
    direction character varying(255) NOT NULL,
    selection_role character varying(255) NOT NULL,
    provider_path_ref character varying(255),
    provider_profile_ref_documents jsonb DEFAULT '{}'::jsonb NOT NULL,
    transport_profile_ref_documents jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: contact_path_templates; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.contact_path_templates (
    path_template_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    path_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    direction character varying(255) NOT NULL,
    selection_role character varying(255) NOT NULL,
    source_endpoint_ref character varying(255),
    provider_path_ref character varying(255),
    provider_profile_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    transport_profile_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    lifecycle_state character varying(255) DEFAULT 'active'::character varying NOT NULL,
    provider_profile_ref_documents jsonb DEFAULT '{}'::jsonb NOT NULL,
    transport_profile_ref_documents jsonb DEFAULT '{}'::jsonb NOT NULL
);

--
-- Name: contact_provider_profiles; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.contact_provider_profiles (
    provider_profile_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    adapter_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    configuration jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    lifecycle_state character varying(255) DEFAULT 'active'::character varying NOT NULL
);

--
-- Name: contact_transport_profiles; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.contact_transport_profiles (
    transport_profile_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    target_scope character varying(255) NOT NULL,
    configuration jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    lifecycle_state character varying(255) DEFAULT 'active'::character varying NOT NULL
);

--
-- Name: ground_station_availability_windows; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.ground_station_availability_windows (
    window_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    ground_station_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    kind character varying(255) NOT NULL,
    starts_at timestamp without time zone NOT NULL,
    ends_at timestamp without time zone,
    eta timestamp without time zone,
    source character varying(255) NOT NULL,
    reported_by jsonb DEFAULT '{}'::jsonb NOT NULL,
    provider_ref character varying(255),
    reason text,
    detail jsonb DEFAULT '{}'::jsonb NOT NULL,
    cleared_at timestamp without time zone,
    cleared_by jsonb,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: ground_stations; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.ground_stations (
    ground_station_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    lifecycle_state character varying(255) NOT NULL,
    display_name character varying(255) NOT NULL,
    provider character varying(255),
    region character varying(255),
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    code character varying(255),
    latitude_deg double precision,
    longitude_deg double precision,
    height_m double precision,
    elevation_mask_deg double precision DEFAULT 5.0 NOT NULL,
    provider_latitude_deg double precision,
    provider_longitude_deg double precision,
    provider_height_m double precision,
    provider_location_provider_id text COLLATE pg_catalog."C",
    provider_location_reported_at timestamp without time zone,
    CONSTRAINT ground_stations_elevation_mask_range CHECK (((elevation_mask_deg >= (0)::double precision) AND (elevation_mask_deg <= (89.9)::double precision))),
    CONSTRAINT ground_stations_location_complete CHECK ((((latitude_deg IS NULL) = (longitude_deg IS NULL)) AND ((latitude_deg IS NULL) = (height_m IS NULL)))),
    CONSTRAINT ground_stations_location_range CHECK ((((latitude_deg IS NULL) OR ((latitude_deg >= ('-90'::integer)::double precision) AND (latitude_deg <= (90)::double precision))) AND ((longitude_deg IS NULL) OR ((longitude_deg >= ('-180'::integer)::double precision) AND (longitude_deg <= (180)::double precision))) AND ((height_m IS NULL) OR ((height_m >= ('-1000'::integer)::double precision) AND (height_m <= (10000)::double precision))))),
    CONSTRAINT ground_stations_provider_location_complete CHECK ((((provider_latitude_deg IS NULL) = (provider_longitude_deg IS NULL)) AND ((provider_latitude_deg IS NULL) = (provider_height_m IS NULL)) AND ((provider_latitude_deg IS NULL) = (provider_location_provider_id IS NULL)) AND ((provider_latitude_deg IS NULL) = (provider_location_reported_at IS NULL)))),
    CONSTRAINT ground_stations_provider_location_range CHECK ((((provider_latitude_deg IS NULL) OR ((provider_latitude_deg >= ('-90'::integer)::double precision) AND (provider_latitude_deg <= (90)::double precision))) AND ((provider_longitude_deg IS NULL) OR ((provider_longitude_deg >= ('-180'::integer)::double precision) AND (provider_longitude_deg <= (180)::double precision))) AND ((provider_height_m IS NULL) OR ((provider_height_m >= ('-1000'::integer)::double precision) AND (provider_height_m <= (10000)::double precision)))))
);

--
-- Name: mission_providers; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.mission_providers (
    provider_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    display_name character varying(255) NOT NULL,
    provider_type character varying(255) NOT NULL,
    client_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    base_url character varying(255) NOT NULL,
    credential_ref character varying(255) NOT NULL,
    environment_ref character varying(255) NOT NULL,
    capabilities_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inventory_sync_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    last_validated_at timestamp without time zone,
    last_synced_at timestamp without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    provider_account_id character varying(255) COLLATE pg_catalog."C",
    provider_account_version integer,
    provider_account_grant_id character varying(255) COLLATE pg_catalog."C",
    provider_account_grant_version integer,
    delivery_policy_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    spacecraft_mappings_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    enabled_service_profile_refs jsonb DEFAULT '{"items": []}'::jsonb NOT NULL,
    enabled_delivery_profile_refs jsonb DEFAULT '{"items": []}'::jsonb NOT NULL,
    permitted_resource_refs character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    preferred_transport_refs jsonb DEFAULT '{"items": []}'::jsonb NOT NULL,
    scheduling_policy_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    fallback_policy_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT mission_providers_complete_account_binding CHECK ((((provider_account_id IS NULL) AND (provider_account_version IS NULL) AND (provider_account_grant_id IS NULL) AND (provider_account_grant_version IS NULL)) OR ((provider_account_id IS NOT NULL) AND (provider_account_version IS NOT NULL) AND (provider_account_grant_id IS NOT NULL) AND (provider_account_grant_version IS NOT NULL))))
);

--
-- Name: orbit_element_sets; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.orbit_element_sets (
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
-- Name: pass_prediction_states; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.pass_prediction_states (
    mission_id text NOT NULL COLLATE pg_catalog."C",
    organization_id text NOT NULL COLLATE pg_catalog."C",
    horizon_end timestamp without time zone NOT NULL,
    computed_at timestamp without time zone NOT NULL,
    unpropagated jsonb DEFAULT '{}'::jsonb NOT NULL,
    not_bracketed jsonb DEFAULT '{}'::jsonb NOT NULL,
    search_basis jsonb DEFAULT '{}'::jsonb NOT NULL
);

--
-- Name: predicted_passes; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.predicted_passes (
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
-- Name: provider_account_grants; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.provider_account_grants (
    provider_account_grant_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_account_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_account_version integer NOT NULL,
    version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    restrictions jsonb DEFAULT '{}'::jsonb NOT NULL,
    granted_by character varying(255),
    granted_at timestamp without time zone NOT NULL,
    grant_reason character varying(255),
    revoked_by character varying(255),
    revoked_at timestamp without time zone,
    revoke_reason character varying(255),
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: provider_account_versions; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.provider_account_versions (
    provider_account_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    provider_type character varying(255) NOT NULL,
    client_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    base_url character varying(255) NOT NULL,
    region_ref character varying(255),
    environment_ref character varying(255) NOT NULL,
    credential_ref character varying(255) NOT NULL,
    event_ingestion_mode character varying(255) NOT NULL,
    event_configuration jsonb DEFAULT '{}'::jsonb NOT NULL,
    request_policy jsonb DEFAULT '{}'::jsonb NOT NULL,
    guardrails jsonb DEFAULT '{}'::jsonb NOT NULL,
    provider_configuration jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by character varying(255),
    created_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: provider_accounts; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.provider_accounts (
    provider_account_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    display_name character varying(255) NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    active_version integer NOT NULL,
    credential_status character varying(255) NOT NULL,
    event_ingestion_status character varying(255) NOT NULL,
    last_validated_at timestamp without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: provider_audit_entries; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.provider_audit_entries (
    provider_audit_entry_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) COLLATE pg_catalog."C",
    provider_account_id character varying(255) COLLATE pg_catalog."C",
    provider_account_grant_id character varying(255) COLLATE pg_catalog."C",
    provider_id character varying(255) COLLATE pg_catalog."C",
    provider_reservation_id character varying(255) COLLATE pg_catalog."C",
    provider_change_id character varying(255) COLLATE pg_catalog."C",
    contact_id character varying(255) COLLATE pg_catalog."C",
    scheduled_contact_id character varying(255) COLLATE pg_catalog."C",
    action character varying(255) NOT NULL,
    outcome character varying(255) NOT NULL,
    provider_occurred_at timestamp without time zone,
    recorded_at timestamp without time zone NOT NULL,
    effective_at timestamp without time zone,
    correlation_id character varying(255) COLLATE pg_catalog."C",
    request_id character varying(255) COLLATE pg_catalog."C",
    client_reference character varying(255),
    provider_event_id character varying(255) COLLATE pg_catalog."C",
    causation_entry_id character varying(255) COLLATE pg_catalog."C",
    supersedes_entry_id character varying(255) COLLATE pg_catalog."C",
    credential_ref character varying(255),
    credential_registry_version integer,
    credential_backend_version character varying(255),
    source_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    actor_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    previous_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    current_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    decision_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    policy_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    evidence_references jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: provider_credentials; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.provider_credentials (
    provider_credential_ref character varying(255) NOT NULL,
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    provider_account_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    registry_version integer NOT NULL,
    backend_type character varying(255) NOT NULL,
    backend_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    backend_reference character varying(255),
    registered_at timestamp without time zone NOT NULL,
    last_resolved_at timestamp without time zone,
    last_rotated_at timestamp without time zone,
    revoked_at timestamp without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT provider_credentials_backend_type_check CHECK ((backend_type IN ('env', 'external'))),
    CONSTRAINT provider_credentials_registry_version_check CHECK ((registry_version > 0)),
    CONSTRAINT provider_credentials_status_check CHECK ((status IN ('active', 'revoked')))
);

--
-- Name: provider_delivery_certificate_generations; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.provider_delivery_certificate_generations (
    fingerprint text NOT NULL,
    public_key_fingerprint text NOT NULL,
    credential_ref text NOT NULL,
    generation integer NOT NULL,
    state text NOT NULL,
    expires_at timestamp(0) without time zone NOT NULL,
    overlap_ends_at timestamp without time zone,
    revoked_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT provider_delivery_certificate_lifecycle CHECK (((generation > 0) AND (((state = 'current'::text) AND (overlap_ends_at IS NULL) AND (revoked_at IS NULL)) OR ((state = 'previous'::text) AND (overlap_ends_at IS NOT NULL) AND (revoked_at IS NULL)) OR ((state = 'revoked'::text) AND (revoked_at IS NOT NULL)))))
);

--
-- Name: provider_delivery_credentials; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.provider_delivery_credentials (
    credential_ref text NOT NULL,
    organization_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    provider_id text NOT NULL COLLATE pg_catalog."C",
    provider_account_id text NOT NULL COLLATE pg_catalog."C",
    provider_account_grant_id text NOT NULL COLLATE pg_catalog."C",
    provider_binding_id text NOT NULL COLLATE pg_catalog."C",
    retired_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: provider_ephemeris_states; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.provider_ephemeris_states (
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
-- Name: provider_event_cursors; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.provider_event_cursors (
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
-- Name: provider_event_inbox; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.provider_event_inbox (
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
-- Name: provider_evidence; Type: TABLE; Schema: ground_network; Owner: -
--

CREATE TABLE ground_network.provider_evidence (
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
-- Name: comms_routing_rules id; Type: DEFAULT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.comms_routing_rules ALTER COLUMN id SET DEFAULT nextval('ground_network.comms_routing_rules_id_seq'::regclass);

--
-- Name: comms_routing_rule_events comms_routing_rule_events_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.comms_routing_rule_events
    ADD CONSTRAINT comms_routing_rule_events_pkey PRIMARY KEY (routing_rule_event_id);

--
-- Name: comms_routing_rules comms_routing_rules_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.comms_routing_rules
    ADD CONSTRAINT comms_routing_rules_pkey PRIMARY KEY (id);

--
-- Name: ground_station_availability_windows ground_station_availability_windows_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.ground_station_availability_windows
    ADD CONSTRAINT ground_station_availability_windows_pkey PRIMARY KEY (window_id);

--
-- Name: orbit_element_sets orbit_element_sets_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.orbit_element_sets
    ADD CONSTRAINT orbit_element_sets_pkey PRIMARY KEY (element_set_id);

--
-- Name: pass_prediction_states pass_prediction_states_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.pass_prediction_states
    ADD CONSTRAINT pass_prediction_states_pkey PRIMARY KEY (mission_id);

--
-- Name: predicted_passes predicted_passes_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.predicted_passes
    ADD CONSTRAINT predicted_passes_pkey PRIMARY KEY (predicted_pass_id);

--
-- Name: provider_accounts provider_accounts_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_accounts
    ADD CONSTRAINT provider_accounts_pkey PRIMARY KEY (provider_account_id);

--
-- Name: provider_audit_entries provider_audit_entries_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_audit_entries
    ADD CONSTRAINT provider_audit_entries_pkey PRIMARY KEY (provider_audit_entry_id);

--
-- Name: provider_credentials provider_credentials_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_credentials
    ADD CONSTRAINT provider_credentials_pkey PRIMARY KEY (provider_credential_ref);

--
-- Name: provider_delivery_certificate_generations provider_delivery_certificate_generations_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_delivery_certificate_generations
    ADD CONSTRAINT provider_delivery_certificate_generations_pkey PRIMARY KEY (fingerprint);

--
-- Name: provider_delivery_credentials provider_delivery_credentials_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_delivery_credentials
    ADD CONSTRAINT provider_delivery_credentials_pkey PRIMARY KEY (credential_ref);

--
-- Name: provider_ephemeris_states provider_ephemeris_states_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_ephemeris_states
    ADD CONSTRAINT provider_ephemeris_states_pkey PRIMARY KEY (mission_id, provider_id, spacecraft_id);

--
-- Name: provider_event_cursors provider_event_cursors_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_event_cursors
    ADD CONSTRAINT provider_event_cursors_pkey PRIMARY KEY (provider_event_cursor_id);

--
-- Name: provider_event_inbox provider_event_inbox_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_event_inbox
    ADD CONSTRAINT provider_event_inbox_pkey PRIMARY KEY (provider_event_inbox_id);

--
-- Name: provider_evidence provider_evidence_pkey; Type: CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_evidence
    ADD CONSTRAINT provider_evidence_pkey PRIMARY KEY (provider_evidence_id);

--
-- Name: comms_routing_rule_events_rule_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX comms_routing_rule_events_rule_idx ON ground_network.comms_routing_rule_events USING btree (organization_id, mission_id, routing_rule_id);

--
-- Name: comms_routing_rules_org_mission_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX comms_routing_rules_org_mission_idx ON ground_network.comms_routing_rules USING btree (organization_id, mission_id);

--
-- Name: comms_routing_rules_profile_route_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX comms_routing_rules_profile_route_idx ON ground_network.comms_routing_rules USING btree (mission_id, spacecraft_id, profile_rule_id, ground_station_id, leg_direction) WHERE ((origin)::text = 'profile'::text);

--
-- Name: comms_routing_rules_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX comms_routing_rules_scope_idx ON ground_network.comms_routing_rules USING btree (mission_id, routing_rule_id);

--
-- Name: comms_routing_rules_spacecraft_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX comms_routing_rules_spacecraft_idx ON ground_network.comms_routing_rules USING btree (organization_id, mission_id, spacecraft_id);

--
-- Name: comms_routing_rules_transport_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX comms_routing_rules_transport_idx ON ground_network.comms_routing_rules USING btree (organization_id, mission_id, transport_id);

--
-- Name: comms_transports_mission_provider_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX comms_transports_mission_provider_idx ON ground_network.comms_transports USING btree (mission_id, mission_provider_id, mission_provider_version);

--
-- Name: comms_transports_org_mission_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX comms_transports_org_mission_idx ON ground_network.comms_transports USING btree (organization_id, mission_id);

--
-- Name: comms_transports_provider_profile_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX comms_transports_provider_profile_idx ON ground_network.comms_transports USING btree (mission_id, materialized_provider_profile_id);

--
-- Name: comms_transports_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX comms_transports_scope_idx ON ground_network.comms_transports USING btree (mission_id, transport_id, version);

--
-- Name: contact_link_assignments_organization_id_mission_id_index; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX contact_link_assignments_organization_id_mission_id_index ON ground_network.contact_link_assignments USING btree (organization_id, mission_id);

--
-- Name: contact_link_assignments_organization_id_mission_id_path_templa; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX contact_link_assignments_organization_id_mission_id_path_templa ON ground_network.contact_link_assignments USING btree (organization_id, mission_id, path_template_id);

--
-- Name: contact_link_assignments_organization_id_mission_id_source_endp; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX contact_link_assignments_organization_id_mission_id_source_endp ON ground_network.contact_link_assignments USING btree (organization_id, mission_id, source_endpoint_ref);

--
-- Name: contact_link_assignments_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX contact_link_assignments_scope_idx ON ground_network.contact_link_assignments USING btree (mission_id, link_assignment_id);

--
-- Name: contact_path_templates_organization_id_mission_id_index; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX contact_path_templates_organization_id_mission_id_index ON ground_network.contact_path_templates USING btree (organization_id, mission_id);

--
-- Name: contact_path_templates_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX contact_path_templates_scope_idx ON ground_network.contact_path_templates USING btree (mission_id, path_template_id, version);

--
-- Name: contact_provider_profiles_organization_id_mission_id_index; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX contact_provider_profiles_organization_id_mission_id_index ON ground_network.contact_provider_profiles USING btree (organization_id, mission_id);

--
-- Name: contact_provider_profiles_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX contact_provider_profiles_scope_idx ON ground_network.contact_provider_profiles USING btree (mission_id, provider_profile_id, version);

--
-- Name: contact_transport_profiles_organization_id_mission_id_index; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX contact_transport_profiles_organization_id_mission_id_index ON ground_network.contact_transport_profiles USING btree (organization_id, mission_id);

--
-- Name: contact_transport_profiles_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX contact_transport_profiles_scope_idx ON ground_network.contact_transport_profiles USING btree (mission_id, transport_profile_id, version);

--
-- Name: ground_station_availability_provider_ref_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX ground_station_availability_provider_ref_idx ON ground_network.ground_station_availability_windows USING btree (mission_id, provider_ref) WHERE (provider_ref IS NOT NULL);

--
-- Name: ground_station_availability_windows_mission_id_ground_station_i; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX ground_station_availability_windows_mission_id_ground_station_i ON ground_network.ground_station_availability_windows USING btree (mission_id, ground_station_id, starts_at);

--
-- Name: ground_stations_code_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX ground_stations_code_idx ON ground_network.ground_stations USING btree (mission_id, code) WHERE ((code IS NOT NULL) AND ((lifecycle_state)::text = 'active'::text));

--
-- Name: ground_stations_org_mission_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX ground_stations_org_mission_idx ON ground_network.ground_stations USING btree (organization_id, mission_id);

--
-- Name: ground_stations_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX ground_stations_scope_idx ON ground_network.ground_stations USING btree (mission_id, ground_station_id);

--
-- Name: mission_providers_org_mission_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX mission_providers_org_mission_idx ON ground_network.mission_providers USING btree (organization_id, mission_id);

--
-- Name: mission_providers_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX mission_providers_scope_idx ON ground_network.mission_providers USING btree (mission_id, provider_id, version);

--
-- Name: orbit_element_sets_history_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX orbit_element_sets_history_idx ON ground_network.orbit_element_sets USING btree (mission_id, spacecraft_id, epoch DESC, element_set_id DESC);

--
-- Name: orbit_element_sets_natural_key; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX orbit_element_sets_natural_key ON ground_network.orbit_element_sets USING btree (mission_id, spacecraft_id, epoch, content_sha256);

--
-- Name: predicted_passes_mission_aos_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX predicted_passes_mission_aos_idx ON ground_network.predicted_passes USING btree (mission_id, aos, predicted_pass_id);

--
-- Name: predicted_passes_mission_long_los_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX predicted_passes_mission_long_los_idx ON ground_network.predicted_passes USING btree (mission_id, los) WHERE ((los - aos) > '1 day'::interval);

--
-- Name: predicted_passes_spacecraft_aos_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX predicted_passes_spacecraft_aos_idx ON ground_network.predicted_passes USING btree (mission_id, spacecraft_id, aos, predicted_pass_id);

--
-- Name: predicted_passes_station_aos_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX predicted_passes_station_aos_idx ON ground_network.predicted_passes USING btree (mission_id, ground_station_id, aos, predicted_pass_id);

--
-- Name: provider_account_grants_mission_state_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_account_grants_mission_state_idx ON ground_network.provider_account_grants USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: provider_account_grants_org_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_account_grants_org_scope_idx ON ground_network.provider_account_grants USING btree (organization_id, mission_id, provider_account_grant_id, version);

--
-- Name: provider_account_grants_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_account_grants_scope_idx ON ground_network.provider_account_grants USING btree (provider_account_grant_id, version);

--
-- Name: provider_account_versions_org_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_account_versions_org_scope_idx ON ground_network.provider_account_versions USING btree (organization_id, provider_account_id, version);

--
-- Name: provider_account_versions_scope_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_account_versions_scope_idx ON ground_network.provider_account_versions USING btree (provider_account_id, version);

--
-- Name: provider_accounts_org_id_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_accounts_org_id_idx ON ground_network.provider_accounts USING btree (organization_id, provider_account_id);

--
-- Name: provider_accounts_org_state_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_accounts_org_state_idx ON ground_network.provider_accounts USING btree (organization_id, lifecycle_state);

--
-- Name: provider_audit_entries_account_time_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_audit_entries_account_time_idx ON ground_network.provider_audit_entries USING btree (organization_id, provider_account_id, recorded_at);

--
-- Name: provider_audit_entries_correlation_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_audit_entries_correlation_idx ON ground_network.provider_audit_entries USING btree (organization_id, correlation_id, recorded_at);

--
-- Name: provider_audit_entries_mission_time_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_audit_entries_mission_time_idx ON ground_network.provider_audit_entries USING btree (organization_id, mission_id, recorded_at);

--
-- Name: provider_audit_entries_org_action_time_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_audit_entries_org_action_time_idx ON ground_network.provider_audit_entries USING btree (organization_id, action, recorded_at);

--
-- Name: provider_audit_entries_org_time_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_audit_entries_org_time_idx ON ground_network.provider_audit_entries USING btree (organization_id, recorded_at);

--
-- Name: provider_credentials_account_status_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_credentials_account_status_idx ON ground_network.provider_credentials USING btree (organization_id, provider_account_id, status);

--
-- Name: provider_delivery_certificate_active_generation_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_delivery_certificate_active_generation_idx ON ground_network.provider_delivery_certificate_generations USING btree (credential_ref, state) WHERE (state = ANY (ARRAY['current'::text, 'previous'::text]));

--
-- Name: provider_delivery_certificate_generation_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_delivery_certificate_generation_idx ON ground_network.provider_delivery_certificate_generations USING btree (credential_ref, generation);

--
-- Name: provider_delivery_certificate_public_key_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_delivery_certificate_public_key_idx ON ground_network.provider_delivery_certificate_generations USING btree (public_key_fingerprint);

--
-- Name: provider_delivery_credential_binding_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_delivery_credential_binding_idx ON ground_network.provider_delivery_credentials USING btree (organization_id, mission_id, provider_binding_id);

--
-- Name: provider_ephemeris_states_due_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_ephemeris_states_due_idx ON ground_network.provider_ephemeris_states USING btree (next_retry_at) WHERE (next_retry_at IS NOT NULL);

--
-- Name: provider_event_cursors_claim_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_event_cursors_claim_idx ON ground_network.provider_event_cursors USING btree (health, lease_expires_at);

--
-- Name: provider_event_cursors_stream_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_event_cursors_stream_idx ON ground_network.provider_event_cursors USING btree (organization_id, provider_account_id, provider_account_version, environment_ref, channel_ref, stream_ref);

--
-- Name: provider_event_inbox_content_identity_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_event_inbox_content_identity_idx ON ground_network.provider_event_inbox USING btree (organization_id, provider_account_id, provider_account_version, environment_ref, channel_ref, provider_event_id, content_sha256);

--
-- Name: provider_event_inbox_identity_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_event_inbox_identity_idx ON ground_network.provider_event_inbox USING btree (organization_id, provider_account_id, provider_account_version, environment_ref, channel_ref, provider_event_id);

--
-- Name: provider_event_inbox_processing_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_event_inbox_processing_idx ON ground_network.provider_event_inbox USING btree (processing_state, received_at);

--
-- Name: provider_evidence_account_time_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE INDEX provider_evidence_account_time_idx ON ground_network.provider_evidence USING btree (organization_id, provider_account_id, captured_at);

--
-- Name: provider_evidence_content_idx; Type: INDEX; Schema: ground_network; Owner: -
--

CREATE UNIQUE INDEX provider_evidence_content_idx ON ground_network.provider_evidence USING btree (organization_id, provider_account_id, schema_type, media_type, content_sha256);

--
-- Name: provider_delivery_certificate_generations delivery_prevent_delete; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER delivery_prevent_delete BEFORE DELETE ON ground_network.provider_delivery_certificate_generations FOR EACH ROW EXECUTE FUNCTION ground_network.cadence_provider_delivery_terminal();

--
-- Name: provider_delivery_credentials delivery_prevent_delete; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER delivery_prevent_delete BEFORE DELETE ON ground_network.provider_delivery_credentials FOR EACH ROW EXECUTE FUNCTION ground_network.cadence_provider_delivery_terminal();

--
-- Name: provider_delivery_certificate_generations delivery_prevent_truncate; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER delivery_prevent_truncate BEFORE TRUNCATE ON ground_network.provider_delivery_certificate_generations FOR EACH STATEMENT EXECUTE FUNCTION ground_network.cadence_provider_delivery_terminal();

--
-- Name: provider_delivery_credentials delivery_prevent_truncate; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER delivery_prevent_truncate BEFORE TRUNCATE ON ground_network.provider_delivery_credentials FOR EACH STATEMENT EXECUTE FUNCTION ground_network.cadence_provider_delivery_terminal();

--
-- Name: provider_delivery_certificate_generations delivery_terminal_update; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER delivery_terminal_update BEFORE UPDATE ON ground_network.provider_delivery_certificate_generations FOR EACH ROW WHEN ((old.state = 'revoked'::text)) EXECUTE FUNCTION ground_network.cadence_provider_delivery_terminal();

--
-- Name: provider_delivery_credentials delivery_terminal_update; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER delivery_terminal_update BEFORE UPDATE ON ground_network.provider_delivery_credentials FOR EACH ROW WHEN ((old.retired_at IS NOT NULL)) EXECUTE FUNCTION ground_network.cadence_provider_delivery_terminal();

--
-- Name: comms_routing_rule_events sync_organization_id_from_mission; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON ground_network.comms_routing_rule_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: comms_routing_rules sync_organization_id_from_mission; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON ground_network.comms_routing_rules FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: comms_transports sync_organization_id_from_mission; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON ground_network.comms_transports FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: ground_station_availability_windows sync_organization_id_from_mission; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON ground_network.ground_station_availability_windows FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: ground_stations sync_organization_id_from_mission; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON ground_network.ground_stations FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_providers sync_organization_id_from_mission; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON ground_network.mission_providers FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: orbit_element_sets sync_organization_id_from_mission; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON ground_network.orbit_element_sets FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: provider_account_grants sync_organization_id_from_mission; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON ground_network.provider_account_grants FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: provider_audit_entries sync_organization_id_from_mission; Type: TRIGGER; Schema: ground_network; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON ground_network.provider_audit_entries FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: comms_routing_rule_events comms_routing_rule_events_org_mission_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.comms_routing_rule_events
    ADD CONSTRAINT comms_routing_rule_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: comms_routing_rules comms_routing_rules_org_mission_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.comms_routing_rules
    ADD CONSTRAINT comms_routing_rules_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: comms_transports comms_transports_mission_provider_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.comms_transports
    ADD CONSTRAINT comms_transports_mission_provider_fk FOREIGN KEY (mission_id, mission_provider_id, mission_provider_version) REFERENCES ground_network.mission_providers(mission_id, provider_id, version);

--
-- Name: comms_transports comms_transports_org_mission_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.comms_transports
    ADD CONSTRAINT comms_transports_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: ground_station_availability_windows ground_station_availability_windows_org_mission_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.ground_station_availability_windows
    ADD CONSTRAINT ground_station_availability_windows_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: ground_stations ground_stations_org_mission_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.ground_stations
    ADD CONSTRAINT ground_stations_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_providers mission_providers_account_version_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.mission_providers
    ADD CONSTRAINT mission_providers_account_version_fk FOREIGN KEY (organization_id, provider_account_id, provider_account_version) REFERENCES ground_network.provider_account_versions(organization_id, provider_account_id, version);

--
-- Name: mission_providers mission_providers_grant_version_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.mission_providers
    ADD CONSTRAINT mission_providers_grant_version_fk FOREIGN KEY (organization_id, mission_id, provider_account_grant_id, provider_account_grant_version) REFERENCES ground_network.provider_account_grants(organization_id, mission_id, provider_account_grant_id, version);

--
-- Name: mission_providers mission_providers_org_mission_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.mission_providers
    ADD CONSTRAINT mission_providers_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: orbit_element_sets orbit_element_sets_org_mission_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.orbit_element_sets
    ADD CONSTRAINT orbit_element_sets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: orbit_element_sets orbit_element_sets_spacecraft_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.orbit_element_sets
    ADD CONSTRAINT orbit_element_sets_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES fleet.mission_spacecraft(organization_id, mission_id, spacecraft_id) ON DELETE CASCADE;

--
-- Name: pass_prediction_states pass_prediction_states_org_mission_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.pass_prediction_states
    ADD CONSTRAINT pass_prediction_states_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id) ON DELETE CASCADE;

--
-- Name: predicted_passes predicted_passes_spacecraft_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.predicted_passes
    ADD CONSTRAINT predicted_passes_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES fleet.mission_spacecraft(organization_id, mission_id, spacecraft_id) ON DELETE CASCADE;

--
-- Name: provider_account_grants provider_account_grants_account_version_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_account_grants
    ADD CONSTRAINT provider_account_grants_account_version_fk FOREIGN KEY (organization_id, provider_account_id, provider_account_version) REFERENCES ground_network.provider_account_versions(organization_id, provider_account_id, version);

--
-- Name: provider_account_grants provider_account_grants_org_mission_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_account_grants
    ADD CONSTRAINT provider_account_grants_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: provider_account_versions provider_account_versions_account_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_account_versions
    ADD CONSTRAINT provider_account_versions_account_fk FOREIGN KEY (organization_id, provider_account_id) REFERENCES ground_network.provider_accounts(organization_id, provider_account_id);

--
-- Name: provider_accounts provider_accounts_org_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_accounts
    ADD CONSTRAINT provider_accounts_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: provider_audit_entries provider_audit_entries_org_mission_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_audit_entries
    ADD CONSTRAINT provider_audit_entries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: provider_delivery_certificate_generations provider_delivery_certificate_generations_credential_ref_fkey; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_delivery_certificate_generations
    ADD CONSTRAINT provider_delivery_certificate_generations_credential_ref_fkey FOREIGN KEY (credential_ref) REFERENCES ground_network.provider_delivery_credentials(credential_ref);

--
-- Name: provider_ephemeris_states provider_ephemeris_states_spacecraft_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_ephemeris_states
    ADD CONSTRAINT provider_ephemeris_states_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES fleet.mission_spacecraft(organization_id, mission_id, spacecraft_id) ON DELETE CASCADE;

--
-- Name: provider_event_cursors provider_event_cursors_account_version_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_event_cursors
    ADD CONSTRAINT provider_event_cursors_account_version_fk FOREIGN KEY (organization_id, provider_account_id, provider_account_version) REFERENCES ground_network.provider_account_versions(organization_id, provider_account_id, version);

--
-- Name: provider_event_inbox provider_event_inbox_account_version_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_event_inbox
    ADD CONSTRAINT provider_event_inbox_account_version_fk FOREIGN KEY (organization_id, provider_account_id, provider_account_version) REFERENCES ground_network.provider_account_versions(organization_id, provider_account_id, version);

--
-- Name: provider_event_inbox provider_event_inbox_cursor_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_event_inbox
    ADD CONSTRAINT provider_event_inbox_cursor_fk FOREIGN KEY (provider_event_cursor_id) REFERENCES ground_network.provider_event_cursors(provider_event_cursor_id);

--
-- Name: provider_event_inbox provider_event_inbox_evidence_fk; Type: FK CONSTRAINT; Schema: ground_network; Owner: -
--

ALTER TABLE ONLY ground_network.provider_event_inbox
    ADD CONSTRAINT provider_event_inbox_evidence_fk FOREIGN KEY (provider_evidence_id) REFERENCES ground_network.provider_evidence(provider_evidence_id);

--
-- PostgreSQL database dump complete
--


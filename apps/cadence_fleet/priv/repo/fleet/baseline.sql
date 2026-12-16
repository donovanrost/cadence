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
-- Name: fleet; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA fleet;

--
-- Name: governed_binding_insert_only(); Type: FUNCTION; Schema: fleet; Owner: -
--

CREATE FUNCTION fleet.governed_binding_insert_only() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION '% is insert-only (#447)', TG_TABLE_NAME;
END;
$$;

--
-- Name: governed_binding_set_storage_immutable(); Type: FUNCTION; Schema: fleet; Owner: -
--

CREATE FUNCTION fleet.governed_binding_set_storage_immutable() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF NEW.storage_form IS DISTINCT FROM OLD.storage_form
     OR NEW.content_sha256 IS DISTINCT FROM OLD.content_sha256
     OR NEW.member_count IS DISTINCT FROM OLD.member_count
     OR NEW.members_sha256 IS DISTINCT FROM OLD.members_sha256 THEN
    RAISE EXCEPTION 'a binding set version''s storage_form, content_sha256, member_count and members_sha256 are immutable (#447)';
  END IF;
  RETURN NEW;
END;
$$;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: activation_change_set_spacecraft; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.activation_change_set_spacecraft (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    change_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision integer NOT NULL,
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C"
);

--
-- Name: activation_decisions; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.activation_decisions (
    activation_decision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    decision character varying(255) NOT NULL,
    actor_kind character varying(255) NOT NULL,
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    actor_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    reason text,
    decided_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT activation_decisions_decision_check CHECK ((decision IN ('approved', 'rejected', 'withdrawn'))),
    CONSTRAINT activation_decisions_reason_unless_approved CHECK (((reason IS NOT NULL) OR ((decision)::text = 'approved'::text)))
);

--
-- Name: activation_executions; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.activation_executions (
    activation_execution_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    executor_actor_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    activation_id character varying(255) COLLATE pg_catalog."C",
    generation bigint,
    binding_set_content_sha256 character varying(255) NOT NULL,
    error_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT activation_executions_status_check CHECK ((status IN ('in_progress', 'succeeded', 'failed')))
);

--
-- Name: activation_fleet_entries; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.activation_fleet_entries (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    entry_sha256 character varying(255) NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    entry jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: activation_fleet_members; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.activation_fleet_members (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_sha256 character varying(255) NOT NULL,
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    entry_sha256 character varying(255) NOT NULL,
    source_endpoint_ids character varying(255)[] NOT NULL,
    commanding_enabled boolean NOT NULL,
    catalog_revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_model_sha256 character varying(255) NOT NULL
);

--
-- Name: activation_fleets; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.activation_fleets (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_sha256 character varying(255) NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    spacecraft_count integer NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: activation_requests; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.activation_requests (
    activation_request_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    binding_set_content_sha256 character varying(255) NOT NULL,
    change_class character varying(255) NOT NULL,
    state character varying(255) NOT NULL,
    requester_actor_kind character varying(255) NOT NULL,
    requester_actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    requester_actor_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    policy_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    requested_at timestamp without time zone NOT NULL,
    decided_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    superseded_by character varying(255),
    superseded_at timestamp without time zone,
    CONSTRAINT activation_requests_state_check CHECK ((state IN ('approval_pending', 'approved', 'rejected', 'withdrawn', 'superseded')))
);

--
-- Name: application_installation_events; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.application_installation_events (
    application_installation_event_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    application_installation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    scope_kind character varying(255) NOT NULL,
    scope_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    application_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    event_type character varying(255) NOT NULL,
    previous_lifecycle_state character varying(255),
    current_lifecycle_state character varying(255) NOT NULL,
    previous_application_version integer,
    current_application_version integer NOT NULL,
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    occurred_at timestamp without time zone NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT application_installation_events_type_check CHECK ((event_type IN ('installed', 'reinstalled', 'enabled', 'disabled', 'uninstalled', 'application_upgraded')))
);

--
-- Name: application_installations; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.application_installations (
    application_installation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    scope_kind character varying(255) NOT NULL,
    scope_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    application_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    application_version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT application_installations_lifecycle_state_check CHECK ((lifecycle_state IN ('installed', 'disabled', 'uninstalled'))),
    CONSTRAINT application_installations_scope_kind_check CHECK ((scope_kind IN ('mission', 'spacecraft'))),
    CONSTRAINT application_installations_scope_ref_check CHECK (((((scope_kind)::text = 'mission'::text) AND ((scope_id)::text = (mission_id)::text) AND (spacecraft_id IS NULL)) OR (((scope_kind)::text = 'spacecraft'::text) AND ((scope_id)::text = (spacecraft_id)::text) AND (spacecraft_id IS NOT NULL)))),
    CONSTRAINT application_installations_version_check CHECK ((application_version > 0))
);

--
-- Name: mission_source_endpoints; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_source_endpoints (
    source_endpoint_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    source_ref character varying(255),
    scid integer,
    display_name character varying(255),
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    relay jsonb
);

--
-- Name: fleet_source_endpoint_directory; Type: VIEW; Schema: fleet; Owner: -
--

CREATE VIEW fleet.fleet_source_endpoint_directory AS
 SELECT mission_source_endpoints.source_endpoint_id AS id,
    mission_source_endpoints.mission_id,
    mission_source_endpoints.organization_id,
    mission_source_endpoints.spacecraft_id,
    mission_source_endpoints.scid,
    mission_source_endpoints.source_ref,
    mission_source_endpoints.display_name
   FROM fleet.mission_source_endpoints;

--
-- Name: mission_spacecraft; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_spacecraft (
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    display_name character varying(255) NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    scid integer,
    spacecraft_type_id character varying(255) COLLATE pg_catalog."C",
    spacecraft_type_version integer,
    lifecycle_state character varying(255) DEFAULT 'active'::character varying NOT NULL,
    archived_at timestamp without time zone,
    archived_by jsonb,
    commanding_enabled boolean,
    telemetry_enabled boolean,
    CONSTRAINT mission_spacecraft_lifecycle_check CHECK ((lifecycle_state IN ('active', 'archived')))
);

--
-- Name: fleet_spacecraft_directory; Type: VIEW; Schema: fleet; Owner: -
--

CREATE VIEW fleet.fleet_spacecraft_directory AS
 SELECT mission_spacecraft.spacecraft_id,
    mission_spacecraft.mission_id,
    mission_spacecraft.organization_id,
    mission_spacecraft.display_name,
    mission_spacecraft.scid,
    mission_spacecraft.lifecycle_state
   FROM fleet.mission_spacecraft;

--
-- Name: governed_binding_artifacts; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.governed_binding_artifacts (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    artifact_sha256 character varying(255) NOT NULL COLLATE pg_catalog."C",
    template jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: governed_binding_rules; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.governed_binding_rules (
    id bigint NOT NULL,
    binding_set_row_id bigint NOT NULL,
    binding_rule_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    handler_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_kind character varying(255),
    apid integer,
    priority integer NOT NULL,
    fanout_mode character varying(255) NOT NULL,
    handler_configuration_type character varying(255),
    handler_configuration_ref jsonb,
    inserted_at timestamp without time zone NOT NULL,
    source_endpoint_ref character varying(255),
    selector_scope jsonb DEFAULT '{}'::jsonb NOT NULL,
    selector_match jsonb DEFAULT '{}'::jsonb NOT NULL,
    capability_config_type character varying(255) DEFAULT 'none'::character varying NOT NULL,
    capability_config_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    capability_instance_id character varying(255) DEFAULT ''::character varying NOT NULL COLLATE pg_catalog."C"
);

--
-- Name: governed_binding_rules_id_seq; Type: SEQUENCE; Schema: fleet; Owner: -
--

CREATE SEQUENCE fleet.governed_binding_rules_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_binding_rules_id_seq; Type: SEQUENCE OWNED BY; Schema: fleet; Owner: -
--

ALTER SEQUENCE fleet.governed_binding_rules_id_seq OWNED BY fleet.governed_binding_rules.id;

--
-- Name: governed_binding_set_members; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.governed_binding_set_members (
    id bigint NOT NULL,
    binding_set_row_id bigint NOT NULL,
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    artifact_sha256 character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255) COLLATE pg_catalog."C",
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: governed_binding_set_members_id_seq; Type: SEQUENCE; Schema: fleet; Owner: -
--

CREATE SEQUENCE fleet.governed_binding_set_members_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_binding_set_members_id_seq; Type: SEQUENCE OWNED BY; Schema: fleet; Owner: -
--

ALTER SEQUENCE fleet.governed_binding_set_members_id_seq OWNED BY fleet.governed_binding_set_members.id;

--
-- Name: governed_binding_sets; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.governed_binding_sets (
    id bigint NOT NULL,
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    storage_form character varying(255) DEFAULT 'rows'::character varying NOT NULL,
    content_sha256 character varying(255),
    member_count integer,
    members_sha256 character varying(255) COLLATE pg_catalog."C",
    CONSTRAINT governed_binding_sets_storage_form CHECK (((((storage_form)::text = 'rows'::text) AND (content_sha256 IS NULL) AND (member_count IS NULL) AND (members_sha256 IS NULL)) OR (((storage_form)::text = 'membership'::text) AND (content_sha256 IS NOT NULL) AND (member_count IS NOT NULL) AND (members_sha256 IS NOT NULL) AND (organization_id IS NOT NULL))))
);

--
-- Name: governed_binding_sets_id_seq; Type: SEQUENCE; Schema: fleet; Owner: -
--

CREATE SEQUENCE fleet.governed_binding_sets_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_binding_sets_id_seq; Type: SEQUENCE OWNED BY; Schema: fleet; Owner: -
--

ALTER SEQUENCE fleet.governed_binding_sets_id_seq OWNED BY fleet.governed_binding_sets.id;

--
-- Name: governed_capability_instances; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.governed_capability_instances (
    id bigint NOT NULL,
    binding_set_row_id bigint NOT NULL,
    capability_instance_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    family_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    target_scope character varying(255) NOT NULL,
    source_endpoint_ref character varying(255),
    lifecycle_state character varying(255) DEFAULT 'active'::character varying NOT NULL,
    capability_config_type character varying(255) DEFAULT 'none'::character varying NOT NULL,
    capability_config_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: governed_capability_instances_id_seq; Type: SEQUENCE; Schema: fleet; Owner: -
--

CREATE SEQUENCE fleet.governed_capability_instances_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_capability_instances_id_seq; Type: SEQUENCE OWNED BY; Schema: fleet; Owner: -
--

ALTER SEQUENCE fleet.governed_capability_instances_id_seq OWNED BY fleet.governed_capability_instances.id;

--
-- Name: governed_derived_telemetry_definitions; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.governed_derived_telemetry_definitions (
    id bigint NOT NULL,
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    derived_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    point_name character varying(255) NOT NULL,
    expression text NOT NULL,
    version integer NOT NULL,
    source_point_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    retired_at timestamp without time zone,
    retired_by character varying(255)
);

--
-- Name: governed_derived_telemetry_definitions_id_seq; Type: SEQUENCE; Schema: fleet; Owner: -
--

CREATE SEQUENCE fleet.governed_derived_telemetry_definitions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_derived_telemetry_definitions_id_seq; Type: SEQUENCE OWNED BY; Schema: fleet; Owner: -
--

ALTER SEQUENCE fleet.governed_derived_telemetry_definitions_id_seq OWNED BY fleet.governed_derived_telemetry_definitions.id;

--
-- Name: mission_active_binding_sets; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_active_binding_sets (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    activated_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    generation bigint NOT NULL,
    binding_set_content_sha256 character varying(255),
    activation_request_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: mission_binding_set_activations; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_binding_set_activations (
    activation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    binding_set_version integer NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    activated_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    generation bigint NOT NULL,
    binding_set_content_sha256 character varying(255),
    activation_request_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: mission_config_change_sets; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_config_change_sets (
    change_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    state character varying(255) NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    base_revision_number integer NOT NULL,
    opened_by jsonb DEFAULT '{}'::jsonb NOT NULL,
    opened_at timestamp without time zone NOT NULL,
    submitted_by jsonb,
    submitted_at timestamp without time zone,
    reason text,
    policy_document jsonb,
    failure_document jsonb,
    applied_revision_number integer,
    closed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    selections jsonb,
    lane character varying(255) DEFAULT 'configuration'::character varying NOT NULL COLLATE pg_catalog."C",
    CONSTRAINT mission_config_change_sets_lane CHECK ((lane IN ('configuration', 'monitoring')))
);

--
-- Name: mission_config_changes; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_config_changes (
    change_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    change_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    author jsonb NOT NULL,
    author_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    staged_at timestamp without time zone NOT NULL,
    summary text NOT NULL,
    source jsonb DEFAULT '{}'::jsonb NOT NULL,
    state character varying(255) NOT NULL,
    "position" integer NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: mission_config_heads; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_config_heads (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision_number integer NOT NULL,
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: mission_config_ops; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_config_ops (
    op_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    change_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    change_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    "position" integer NOT NULL,
    kind character varying(255) NOT NULL,
    entity_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    action character varying(255) NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    base jsonb DEFAULT '{}'::jsonb NOT NULL,
    touched_paths character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL
);

--
-- Name: mission_config_reviews; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_config_reviews (
    review_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    change_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    decision character varying(255) NOT NULL,
    actor jsonb NOT NULL,
    comment text,
    decided_at timestamp without time zone NOT NULL,
    subject_version integer NOT NULL,
    subject_digest character varying(255) NOT NULL,
    policy_document jsonb NOT NULL,
    separated_from character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    admin_mode boolean NOT NULL,
    CONSTRAINT mission_config_reviews_comment_unless_approved CHECK (((comment IS NOT NULL) OR (decision IN ('approved', 'not_required')))),
    CONSTRAINT mission_config_reviews_decision_check CHECK ((decision IN ('approved', 'sent_back', 'not_required'))),
    CONSTRAINT mission_config_reviews_subject_digest_check CHECK (((subject_digest)::text ~ '^[0-9a-f]{64}$'::text))
);

--
-- Name: mission_config_revision_entries; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_config_revision_entries (
    entry_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision_number integer NOT NULL,
    "position" integer NOT NULL,
    kind character varying(255) NOT NULL,
    entity_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    op character varying(255) NOT NULL,
    before jsonb,
    after jsonb,
    paths character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL
);

--
-- Name: mission_config_revisions; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_config_revisions (
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision_number integer NOT NULL,
    kind character varying(255) NOT NULL,
    change_set_id character varying(255) COLLATE pg_catalog."C",
    rolls_back_to integer,
    applied_by jsonb DEFAULT '{}'::jsonb NOT NULL,
    applied_at timestamp without time zone NOT NULL,
    reason text NOT NULL,
    approvals jsonb[] DEFAULT ARRAY[]::jsonb[] NOT NULL,
    summary text NOT NULL,
    entry_count integer DEFAULT 0 NOT NULL,
    activation_id character varying(255) COLLATE pg_catalog."C",
    generation bigint,
    content_sha256 character varying(255),
    submitted_by jsonb NOT NULL
);

--
-- Name: mission_generation_receipts; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_generation_receipts (
    organization_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    generation bigint NOT NULL,
    activation_id text NOT NULL COLLATE pg_catalog."C",
    binding_set_id text NOT NULL COLLATE pg_catalog."C",
    binding_set_version bigint NOT NULL,
    applied_at timestamp without time zone NOT NULL
);

--
-- Name: mission_model_decisions; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_model_decisions (
    decision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    composition_id character varying(255) COLLATE pg_catalog."C",
    decision character varying(255) NOT NULL,
    actor jsonb NOT NULL,
    reason text NOT NULL,
    subject jsonb NOT NULL,
    policy_document jsonb NOT NULL,
    admin_mode boolean NOT NULL,
    operation_id character varying(255) COLLATE pg_catalog."C",
    decided_at timestamp without time zone NOT NULL,
    CONSTRAINT mission_model_decisions_decision_check CHECK (((decision)::text = 'withdrawn'::text)),
    CONSTRAINT mission_model_decisions_reason_check CHECK ((length(btrim(reason)) > 0))
);

--
-- Name: mission_spacecraft_types; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.mission_spacecraft_types (
    spacecraft_type_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    display_name character varying(255) NOT NULL,
    downlink_protocol character varying(255) NOT NULL,
    uplink_protocol character varying(255) NOT NULL,
    packet_protocol character varying(255) NOT NULL,
    frame_parameters jsonb DEFAULT '{}'::jsonb NOT NULL,
    applications jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    catalog_revision_id character varying(255) COLLATE pg_catalog."C",
    routing_rules jsonb[] DEFAULT ARRAY[]::jsonb[] NOT NULL,
    handled_apids integer[],
    composition_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: spacecraft_config_overrides; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.spacecraft_config_overrides (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    path character varying(255) NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    value jsonb NOT NULL,
    reason text,
    set_by jsonb,
    set_in_revision integer,
    set_at timestamp without time zone NOT NULL
);

--
-- Name: spacecraft_configuration_artifacts; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.spacecraft_configuration_artifacts (
    organization_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    sha256 text NOT NULL COLLATE pg_catalog."C",
    document jsonb NOT NULL,
    catalog_revision_id text COLLATE pg_catalog."C",
    composition_id text COLLATE pg_catalog."C",
    effective_revision_id text COLLATE pg_catalog."C",
    CONSTRAINT configuration_artifact_without_endpoint CHECK ((NOT (document ? 'telemetry_source_endpoint_id'::text)))
);

--
-- Name: spacecraft_configuration_assignments; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.spacecraft_configuration_assignments (
    configuration_revision_id text NOT NULL COLLATE pg_catalog."C",
    organization_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    spacecraft_id text NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    artifact_sha256 text NOT NULL COLLATE pg_catalog."C",
    application_basis text NOT NULL COLLATE pg_catalog."C",
    created_by text NOT NULL COLLATE pg_catalog."C",
    change_set_id text COLLATE pg_catalog."C",
    change_set_revision integer,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT positive_assignment_version CHECK ((version > 0))
);

--
-- Name: spacecraft_configuration_heads; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.spacecraft_configuration_heads (
    organization_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    spacecraft_id text NOT NULL COLLATE pg_catalog."C",
    configuration_revision_id text NOT NULL COLLATE pg_catalog."C"
);

--
-- Name: spacecraft_configuration_review_members; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.spacecraft_configuration_review_members (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    review_sha256 character varying(255) NOT NULL,
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    configuration_revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    configuration_token character varying(255) NOT NULL
);

--
-- Name: spacecraft_configuration_reviews; Type: TABLE; Schema: fleet; Owner: -
--

CREATE TABLE fleet.spacecraft_configuration_reviews (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    review_sha256 character varying(255) NOT NULL,
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_count integer NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: governed_binding_rules id; Type: DEFAULT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_binding_rules ALTER COLUMN id SET DEFAULT nextval('fleet.governed_binding_rules_id_seq'::regclass);

--
-- Name: governed_binding_set_members id; Type: DEFAULT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_binding_set_members ALTER COLUMN id SET DEFAULT nextval('fleet.governed_binding_set_members_id_seq'::regclass);

--
-- Name: governed_binding_sets id; Type: DEFAULT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_binding_sets ALTER COLUMN id SET DEFAULT nextval('fleet.governed_binding_sets_id_seq'::regclass);

--
-- Name: governed_capability_instances id; Type: DEFAULT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_capability_instances ALTER COLUMN id SET DEFAULT nextval('fleet.governed_capability_instances_id_seq'::regclass);

--
-- Name: governed_derived_telemetry_definitions id; Type: DEFAULT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_derived_telemetry_definitions ALTER COLUMN id SET DEFAULT nextval('fleet.governed_derived_telemetry_definitions_id_seq'::regclass);

--
-- Name: activation_change_set_spacecraft activation_change_set_spacecraft_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_change_set_spacecraft
    ADD CONSTRAINT activation_change_set_spacecraft_pkey PRIMARY KEY (mission_id, change_set_id, revision, spacecraft_id);

--
-- Name: activation_decisions activation_decisions_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_decisions
    ADD CONSTRAINT activation_decisions_pkey PRIMARY KEY (activation_decision_id);

--
-- Name: activation_executions activation_executions_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_executions
    ADD CONSTRAINT activation_executions_pkey PRIMARY KEY (activation_execution_id);

--
-- Name: activation_fleet_entries activation_fleet_entries_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_fleet_entries
    ADD CONSTRAINT activation_fleet_entries_pkey PRIMARY KEY (mission_id, entry_sha256);

--
-- Name: activation_fleet_members activation_fleet_members_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_fleet_members
    ADD CONSTRAINT activation_fleet_members_pkey PRIMARY KEY (mission_id, fleet_sha256, spacecraft_id);

--
-- Name: activation_fleets activation_fleets_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_fleets
    ADD CONSTRAINT activation_fleets_pkey PRIMARY KEY (mission_id, fleet_sha256);

--
-- Name: activation_requests activation_requests_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_requests
    ADD CONSTRAINT activation_requests_pkey PRIMARY KEY (activation_request_id);

--
-- Name: application_installation_events application_installation_events_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.application_installation_events
    ADD CONSTRAINT application_installation_events_pkey PRIMARY KEY (application_installation_event_id);

--
-- Name: application_installations application_installations_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.application_installations
    ADD CONSTRAINT application_installations_pkey PRIMARY KEY (application_installation_id);

--
-- Name: governed_binding_artifacts governed_binding_artifacts_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_binding_artifacts
    ADD CONSTRAINT governed_binding_artifacts_pkey PRIMARY KEY (organization_id, mission_id, artifact_sha256);

--
-- Name: governed_binding_rules governed_binding_rules_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_binding_rules
    ADD CONSTRAINT governed_binding_rules_pkey PRIMARY KEY (id);

--
-- Name: governed_binding_set_members governed_binding_set_members_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_binding_set_members
    ADD CONSTRAINT governed_binding_set_members_pkey PRIMARY KEY (id);

--
-- Name: governed_binding_sets governed_binding_sets_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_binding_sets
    ADD CONSTRAINT governed_binding_sets_pkey PRIMARY KEY (id);

--
-- Name: governed_capability_instances governed_capability_instances_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_capability_instances
    ADD CONSTRAINT governed_capability_instances_pkey PRIMARY KEY (id);

--
-- Name: governed_derived_telemetry_definitions governed_derived_telemetry_definitions_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_derived_telemetry_definitions
    ADD CONSTRAINT governed_derived_telemetry_definitions_pkey PRIMARY KEY (id);

--
-- Name: mission_active_binding_sets mission_active_binding_sets_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_active_binding_sets
    ADD CONSTRAINT mission_active_binding_sets_pkey PRIMARY KEY (mission_id);

--
-- Name: mission_binding_set_activations mission_binding_set_activations_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_binding_set_activations
    ADD CONSTRAINT mission_binding_set_activations_pkey PRIMARY KEY (activation_id);

--
-- Name: mission_config_change_sets mission_config_change_sets_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_change_sets
    ADD CONSTRAINT mission_config_change_sets_pkey PRIMARY KEY (change_set_id);

--
-- Name: mission_config_changes mission_config_changes_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_changes
    ADD CONSTRAINT mission_config_changes_pkey PRIMARY KEY (change_id);

--
-- Name: mission_config_heads mission_config_heads_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_heads
    ADD CONSTRAINT mission_config_heads_pkey PRIMARY KEY (mission_id);

--
-- Name: mission_config_ops mission_config_ops_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_ops
    ADD CONSTRAINT mission_config_ops_pkey PRIMARY KEY (op_id);

--
-- Name: mission_config_reviews mission_config_reviews_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_reviews
    ADD CONSTRAINT mission_config_reviews_pkey PRIMARY KEY (review_id);

--
-- Name: mission_config_revision_entries mission_config_revision_entries_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_revision_entries
    ADD CONSTRAINT mission_config_revision_entries_pkey PRIMARY KEY (entry_id);

--
-- Name: mission_config_revisions mission_config_revisions_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_revisions
    ADD CONSTRAINT mission_config_revisions_pkey PRIMARY KEY (revision_id);

--
-- Name: mission_generation_receipts mission_generation_receipts_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_generation_receipts
    ADD CONSTRAINT mission_generation_receipts_pkey PRIMARY KEY (organization_id, mission_id, generation);

--
-- Name: mission_model_decisions mission_model_decisions_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_model_decisions
    ADD CONSTRAINT mission_model_decisions_pkey PRIMARY KEY (decision_id);

--
-- Name: mission_source_endpoints mission_source_endpoints_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_source_endpoints
    ADD CONSTRAINT mission_source_endpoints_pkey PRIMARY KEY (source_endpoint_id);

--
-- Name: mission_spacecraft mission_spacecraft_org_scope_idx_uniq; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_spacecraft
    ADD CONSTRAINT mission_spacecraft_org_scope_idx_uniq UNIQUE (organization_id, mission_id, spacecraft_id);

--
-- Name: mission_spacecraft mission_spacecraft_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_spacecraft
    ADD CONSTRAINT mission_spacecraft_pkey PRIMARY KEY (spacecraft_id);

--
-- Name: mission_spacecraft mission_spacecraft_scope_idx_uniq; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_spacecraft
    ADD CONSTRAINT mission_spacecraft_scope_idx_uniq UNIQUE (mission_id, spacecraft_id);

--
-- Name: spacecraft_config_overrides spacecraft_config_overrides_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_config_overrides
    ADD CONSTRAINT spacecraft_config_overrides_pkey PRIMARY KEY (mission_id, spacecraft_id, path);

--
-- Name: spacecraft_configuration_artifacts spacecraft_configuration_artifacts_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_configuration_artifacts
    ADD CONSTRAINT spacecraft_configuration_artifacts_pkey PRIMARY KEY (organization_id, mission_id, sha256);

--
-- Name: spacecraft_configuration_assignments spacecraft_configuration_assignments_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_configuration_assignments
    ADD CONSTRAINT spacecraft_configuration_assignments_pkey PRIMARY KEY (configuration_revision_id);

--
-- Name: spacecraft_configuration_heads spacecraft_configuration_heads_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_configuration_heads
    ADD CONSTRAINT spacecraft_configuration_heads_pkey PRIMARY KEY (organization_id, mission_id, spacecraft_id);

--
-- Name: spacecraft_configuration_review_members spacecraft_configuration_review_members_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_configuration_review_members
    ADD CONSTRAINT spacecraft_configuration_review_members_pkey PRIMARY KEY (mission_id, review_sha256, spacecraft_id);

--
-- Name: spacecraft_configuration_reviews spacecraft_configuration_reviews_pkey; Type: CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_configuration_reviews
    ADD CONSTRAINT spacecraft_configuration_reviews_pkey PRIMARY KEY (mission_id, review_sha256);

--
-- Name: activation_change_set_spacecraft_spacecraft_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX activation_change_set_spacecraft_spacecraft_idx ON fleet.activation_change_set_spacecraft USING btree (organization_id, mission_id, spacecraft_id);

--
-- Name: activation_decisions_request_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX activation_decisions_request_idx ON fleet.activation_decisions USING btree (activation_request_id, decided_at);

--
-- Name: activation_executions_request_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX activation_executions_request_idx ON fleet.activation_executions USING btree (activation_request_id);

--
-- Name: activation_fleet_members_commanding_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX activation_fleet_members_commanding_idx ON fleet.activation_fleet_members USING btree (mission_id, fleet_sha256, commanding_enabled);

--
-- Name: activation_fleet_members_sources_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX activation_fleet_members_sources_idx ON fleet.activation_fleet_members USING gin (source_endpoint_ids);

--
-- Name: activation_requests_review_sha256_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX activation_requests_review_sha256_idx ON fleet.activation_requests USING btree (organization_id, mission_id, ((metadata #>> '{value,configuration_review,review,sha256}'::text[]))) WHERE ((metadata #>> '{value,configuration_review,review,sha256}'::text[]) IS NOT NULL);

--
-- Name: activation_requests_scope_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX activation_requests_scope_idx ON fleet.activation_requests USING btree (organization_id, mission_id, requested_at);

--
-- Name: application_installation_events_installation_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX application_installation_events_installation_idx ON fleet.application_installation_events USING btree (application_installation_id, occurred_at);

--
-- Name: application_installations_host_scope_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX application_installations_host_scope_idx ON fleet.application_installations USING btree (organization_id, mission_id, scope_kind, scope_id);

--
-- Name: application_installations_scope_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX application_installations_scope_idx ON fleet.application_installations USING btree (organization_id, mission_id, scope_kind, scope_id, application_key);

--
-- Name: governed_binding_rules_binding_set_row_id_priority_index; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX governed_binding_rules_binding_set_row_id_priority_index ON fleet.governed_binding_rules USING btree (binding_set_row_id, priority);

--
-- Name: governed_binding_rules_binding_set_rule_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX governed_binding_rules_binding_set_rule_idx ON fleet.governed_binding_rules USING btree (binding_set_row_id, binding_rule_id);

--
-- Name: governed_binding_rules_instance_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX governed_binding_rules_instance_idx ON fleet.governed_binding_rules USING btree (binding_set_row_id, capability_instance_id);

--
-- Name: governed_binding_rules_source_endpoint_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX governed_binding_rules_source_endpoint_idx ON fleet.governed_binding_rules USING btree (binding_set_row_id, source_endpoint_ref);

--
-- Name: governed_binding_set_members_endpoint_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX governed_binding_set_members_endpoint_idx ON fleet.governed_binding_set_members USING btree (binding_set_row_id, COALESCE(source_endpoint_ref, ''::character varying));

--
-- Name: governed_binding_sets_scope_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX governed_binding_sets_scope_idx ON fleet.governed_binding_sets USING btree (mission_id, binding_set_id, version);

--
-- Name: governed_binding_sets_tenant_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX governed_binding_sets_tenant_idx ON fleet.governed_binding_sets USING btree (id, organization_id, mission_id);

--
-- Name: governed_capability_instances_binding_set_instance_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX governed_capability_instances_binding_set_instance_idx ON fleet.governed_capability_instances USING btree (binding_set_row_id, capability_instance_id);

--
-- Name: governed_capability_instances_binding_set_row_id_index; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX governed_capability_instances_binding_set_row_id_index ON fleet.governed_capability_instances USING btree (binding_set_row_id);

--
-- Name: governed_derived_telemetry_definitions_mission_id_point_id_inde; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX governed_derived_telemetry_definitions_mission_id_point_id_inde ON fleet.governed_derived_telemetry_definitions USING btree (mission_id, point_id);

--
-- Name: governed_derived_telemetry_definitions_scope_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX governed_derived_telemetry_definitions_scope_idx ON fleet.governed_derived_telemetry_definitions USING btree (mission_id, derived_definition_id, version);

--
-- Name: mission_binding_set_activations_generation_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX mission_binding_set_activations_generation_idx ON fleet.mission_binding_set_activations USING btree (mission_id, generation);

--
-- Name: mission_binding_set_activations_request_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX mission_binding_set_activations_request_idx ON fleet.mission_binding_set_activations USING btree (activation_request_id) WHERE (activation_request_id IS NOT NULL);

--
-- Name: mission_binding_set_activations_scope_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_binding_set_activations_scope_idx ON fleet.mission_binding_set_activations USING btree (mission_id, activated_at);

--
-- Name: mission_config_change_sets_mission_id_state_index; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_config_change_sets_mission_id_state_index ON fleet.mission_config_change_sets USING btree (mission_id, state);

--
-- Name: mission_config_change_sets_one_active_configuration_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX mission_config_change_sets_one_active_configuration_idx ON fleet.mission_config_change_sets USING btree (mission_id) WHERE (((lane)::text = 'configuration'::text) AND (state IN ('open', 'in_review')));

--
-- Name: mission_config_change_sets_one_open_monitoring_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX mission_config_change_sets_one_open_monitoring_idx ON fleet.mission_config_change_sets USING btree (mission_id) WHERE (((lane)::text = 'monitoring'::text) AND ((state)::text = 'open'::text));

--
-- Name: mission_config_change_sets_tenant_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX mission_config_change_sets_tenant_idx ON fleet.mission_config_change_sets USING btree (organization_id, mission_id, change_set_id);

--
-- Name: mission_config_changes_change_set_id_position_index; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_config_changes_change_set_id_position_index ON fleet.mission_config_changes USING btree (change_set_id, "position");

--
-- Name: mission_config_ops_change_id_position_index; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_config_ops_change_id_position_index ON fleet.mission_config_ops USING btree (change_id, "position");

--
-- Name: mission_config_ops_change_set_id_kind_entity_id_index; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_config_ops_change_set_id_kind_entity_id_index ON fleet.mission_config_ops USING btree (change_set_id, kind, entity_id);

--
-- Name: mission_config_reviews_change_set_id_index; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_config_reviews_change_set_id_index ON fleet.mission_config_reviews USING btree (change_set_id);

--
-- Name: mission_config_reviews_organization_id_decided_at_DESC_review_i; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX "mission_config_reviews_organization_id_decided_at_DESC_review_i" ON fleet.mission_config_reviews USING btree (organization_id, decided_at DESC, review_id DESC);

--
-- Name: mission_config_revision_entries_entity_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_config_revision_entries_entity_idx ON fleet.mission_config_revision_entries USING btree (mission_id, kind, entity_id, revision_number);

--
-- Name: mission_config_revision_entries_revision_id_index; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_config_revision_entries_revision_id_index ON fleet.mission_config_revision_entries USING btree (revision_id);

--
-- Name: mission_config_revisions_number_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX mission_config_revisions_number_idx ON fleet.mission_config_revisions USING btree (mission_id, revision_number);

--
-- Name: mission_generation_receipts_applied_at_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_generation_receipts_applied_at_idx ON fleet.mission_generation_receipts USING btree (organization_id, mission_id, applied_at, generation);

--
-- Name: mission_model_decisions_organization_id_mission_id_revision_id_; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_model_decisions_organization_id_mission_id_revision_id_ ON fleet.mission_model_decisions USING btree (organization_id, mission_id, revision_id);

--
-- Name: mission_model_decisions_revision_id_decision_index; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX mission_model_decisions_revision_id_decision_index ON fleet.mission_model_decisions USING btree (revision_id, decision);

--
-- Name: mission_source_endpoints_reference_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX mission_source_endpoints_reference_idx ON fleet.mission_source_endpoints USING btree (mission_id, COALESCE(spacecraft_id, ''::character varying), source_ref) WHERE (source_ref IS NOT NULL);

--
-- Name: mission_source_endpoints_source_ref_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_source_endpoints_source_ref_idx ON fleet.mission_source_endpoints USING btree (mission_id, source_ref);

--
-- Name: mission_source_endpoints_spacecraft_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_source_endpoints_spacecraft_idx ON fleet.mission_source_endpoints USING btree (mission_id, spacecraft_id);

--
-- Name: mission_spacecraft_active_mission_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_spacecraft_active_mission_idx ON fleet.mission_spacecraft USING btree (mission_id) WHERE ((lifecycle_state)::text = 'active'::text);

--
-- Name: mission_spacecraft_name_cursor_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_spacecraft_name_cursor_idx ON fleet.mission_spacecraft USING btree (organization_id, mission_id, display_name COLLATE "C", spacecraft_id);

--
-- Name: mission_spacecraft_org_mission_scid_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX mission_spacecraft_org_mission_scid_idx ON fleet.mission_spacecraft USING btree (organization_id, mission_id, scid) WHERE (scid IS NOT NULL);

--
-- Name: mission_spacecraft_org_mission_type_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_spacecraft_org_mission_type_idx ON fleet.mission_spacecraft USING btree (organization_id, mission_id, spacecraft_type_id) WHERE (spacecraft_type_id IS NOT NULL);

--
-- Name: mission_spacecraft_types_org_mission_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX mission_spacecraft_types_org_mission_idx ON fleet.mission_spacecraft_types USING btree (organization_id, mission_id);

--
-- Name: mission_spacecraft_types_scope_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX mission_spacecraft_types_scope_idx ON fleet.mission_spacecraft_types USING btree (mission_id, spacecraft_type_id, version);

--
-- Name: spacecraft_configuration_assignments_head_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX spacecraft_configuration_assignments_head_idx ON fleet.spacecraft_configuration_assignments USING btree (organization_id, mission_id, spacecraft_id, configuration_revision_id);

--
-- Name: spacecraft_configuration_assignments_version_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE UNIQUE INDEX spacecraft_configuration_assignments_version_idx ON fleet.spacecraft_configuration_assignments USING btree (organization_id, mission_id, spacecraft_id, version);

--
-- Name: spacecraft_configuration_review_members_spacecraft_idx; Type: INDEX; Schema: fleet; Owner: -
--

CREATE INDEX spacecraft_configuration_review_members_spacecraft_idx ON fleet.spacecraft_configuration_review_members USING btree (organization_id, mission_id, spacecraft_id);

--
-- Name: activation_change_set_spacecraft activation_change_set_spacecraft_append_only_rows; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER activation_change_set_spacecraft_append_only_rows BEFORE DELETE OR UPDATE ON fleet.activation_change_set_spacecraft FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: activation_change_set_spacecraft activation_change_set_spacecraft_append_only_truncate; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER activation_change_set_spacecraft_append_only_truncate BEFORE TRUNCATE ON fleet.activation_change_set_spacecraft FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: activation_decisions activation_decisions_append_only_rows; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER activation_decisions_append_only_rows BEFORE DELETE OR UPDATE ON fleet.activation_decisions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: activation_decisions activation_decisions_append_only_truncate; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER activation_decisions_append_only_truncate BEFORE TRUNCATE ON fleet.activation_decisions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: governed_binding_artifacts governed_binding_artifacts_insert_only; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER governed_binding_artifacts_insert_only BEFORE UPDATE ON fleet.governed_binding_artifacts FOR EACH ROW EXECUTE FUNCTION fleet.governed_binding_insert_only();

--
-- Name: governed_binding_set_members governed_binding_set_members_insert_only; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER governed_binding_set_members_insert_only BEFORE DELETE OR UPDATE ON fleet.governed_binding_set_members FOR EACH ROW EXECUTE FUNCTION fleet.governed_binding_insert_only();

--
-- Name: governed_binding_sets governed_binding_sets_storage_immutable; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER governed_binding_sets_storage_immutable BEFORE UPDATE ON fleet.governed_binding_sets FOR EACH ROW EXECUTE FUNCTION fleet.governed_binding_set_storage_immutable();

--
-- Name: mission_config_reviews mission_config_reviews_append_only_rows; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER mission_config_reviews_append_only_rows BEFORE DELETE OR UPDATE ON fleet.mission_config_reviews FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_config_reviews mission_config_reviews_append_only_truncate; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER mission_config_reviews_append_only_truncate BEFORE TRUNCATE ON fleet.mission_config_reviews FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_config_revisions mission_config_revisions_append_only_rows; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER mission_config_revisions_append_only_rows BEFORE DELETE OR UPDATE ON fleet.mission_config_revisions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_config_revisions mission_config_revisions_append_only_truncate; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER mission_config_revisions_append_only_truncate BEFORE TRUNCATE ON fleet.mission_config_revisions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_generation_receipts mission_generation_receipts_append_only_rows; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER mission_generation_receipts_append_only_rows BEFORE DELETE OR UPDATE ON fleet.mission_generation_receipts FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_generation_receipts mission_generation_receipts_append_only_truncate; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER mission_generation_receipts_append_only_truncate BEFORE TRUNCATE ON fleet.mission_generation_receipts FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_model_decisions mission_model_decisions_append_only_rows; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER mission_model_decisions_append_only_rows BEFORE DELETE OR UPDATE ON fleet.mission_model_decisions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_model_decisions mission_model_decisions_append_only_truncate; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER mission_model_decisions_append_only_truncate BEFORE TRUNCATE ON fleet.mission_model_decisions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_artifacts spacecraft_configuration_artifacts_append_only_rows; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER spacecraft_configuration_artifacts_append_only_rows BEFORE DELETE OR UPDATE ON fleet.spacecraft_configuration_artifacts FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_artifacts spacecraft_configuration_artifacts_append_only_truncate; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER spacecraft_configuration_artifacts_append_only_truncate BEFORE TRUNCATE ON fleet.spacecraft_configuration_artifacts FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_assignments spacecraft_configuration_assignments_append_only_rows; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER spacecraft_configuration_assignments_append_only_rows BEFORE DELETE OR UPDATE ON fleet.spacecraft_configuration_assignments FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_assignments spacecraft_configuration_assignments_append_only_truncate; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER spacecraft_configuration_assignments_append_only_truncate BEFORE TRUNCATE ON fleet.spacecraft_configuration_assignments FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_review_members spacecraft_configuration_review_members_append_only_rows; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER spacecraft_configuration_review_members_append_only_rows BEFORE DELETE OR UPDATE ON fleet.spacecraft_configuration_review_members FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_review_members spacecraft_configuration_review_members_append_only_truncate; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER spacecraft_configuration_review_members_append_only_truncate BEFORE TRUNCATE ON fleet.spacecraft_configuration_review_members FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_reviews spacecraft_configuration_reviews_append_only_rows; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER spacecraft_configuration_reviews_append_only_rows BEFORE DELETE OR UPDATE ON fleet.spacecraft_configuration_reviews FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_reviews spacecraft_configuration_reviews_append_only_truncate; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER spacecraft_configuration_reviews_append_only_truncate BEFORE TRUNCATE ON fleet.spacecraft_configuration_reviews FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: activation_change_set_spacecraft sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.activation_change_set_spacecraft FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: activation_fleet_entries sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.activation_fleet_entries FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: activation_fleet_members sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.activation_fleet_members FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: activation_fleets sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.activation_fleets FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: governed_binding_sets sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.governed_binding_sets FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: governed_derived_telemetry_definitions sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.governed_derived_telemetry_definitions FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_active_binding_sets sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.mission_active_binding_sets FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_binding_set_activations sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.mission_binding_set_activations FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_source_endpoints sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.mission_source_endpoints FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_spacecraft sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.mission_spacecraft FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_spacecraft_types sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.mission_spacecraft_types FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: spacecraft_config_overrides sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.spacecraft_config_overrides FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: spacecraft_configuration_review_members sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.spacecraft_configuration_review_members FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: spacecraft_configuration_reviews sync_organization_id_from_mission; Type: TRIGGER; Schema: fleet; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON fleet.spacecraft_configuration_reviews FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: activation_change_set_spacecraft activation_change_set_spacecraft_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_change_set_spacecraft
    ADD CONSTRAINT activation_change_set_spacecraft_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: activation_decisions activation_decisions_activation_request_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_decisions
    ADD CONSTRAINT activation_decisions_activation_request_id_fkey FOREIGN KEY (activation_request_id) REFERENCES fleet.activation_requests(activation_request_id) ON DELETE RESTRICT;

--
-- Name: activation_executions activation_executions_activation_request_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_executions
    ADD CONSTRAINT activation_executions_activation_request_id_fkey FOREIGN KEY (activation_request_id) REFERENCES fleet.activation_requests(activation_request_id) ON DELETE RESTRICT;

--
-- Name: activation_fleet_entries activation_fleet_entries_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_fleet_entries
    ADD CONSTRAINT activation_fleet_entries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: activation_fleet_members activation_fleet_members_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_fleet_members
    ADD CONSTRAINT activation_fleet_members_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: activation_fleets activation_fleets_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_fleets
    ADD CONSTRAINT activation_fleets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: activation_requests activation_requests_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.activation_requests
    ADD CONSTRAINT activation_requests_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: application_installation_events application_installation_events_installation_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.application_installation_events
    ADD CONSTRAINT application_installation_events_installation_fk FOREIGN KEY (application_installation_id) REFERENCES fleet.application_installations(application_installation_id) ON DELETE CASCADE;

--
-- Name: application_installations application_installations_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.application_installations
    ADD CONSTRAINT application_installations_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id) ON DELETE CASCADE;

--
-- Name: application_installations application_installations_spacecraft_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.application_installations
    ADD CONSTRAINT application_installations_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES fleet.mission_spacecraft(organization_id, mission_id, spacecraft_id) ON DELETE CASCADE;

--
-- Name: governed_binding_rules governed_binding_rules_binding_set_row_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_binding_rules
    ADD CONSTRAINT governed_binding_rules_binding_set_row_id_fkey FOREIGN KEY (binding_set_row_id) REFERENCES fleet.governed_binding_sets(id) ON DELETE CASCADE;

--
-- Name: governed_binding_set_members governed_binding_set_members_artifact_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_binding_set_members
    ADD CONSTRAINT governed_binding_set_members_artifact_fkey FOREIGN KEY (organization_id, mission_id, artifact_sha256) REFERENCES fleet.governed_binding_artifacts(organization_id, mission_id, artifact_sha256) ON DELETE RESTRICT;

--
-- Name: governed_binding_set_members governed_binding_set_members_set_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_binding_set_members
    ADD CONSTRAINT governed_binding_set_members_set_fkey FOREIGN KEY (binding_set_row_id, organization_id, mission_id) REFERENCES fleet.governed_binding_sets(id, organization_id, mission_id) ON DELETE RESTRICT;

--
-- Name: governed_binding_sets governed_binding_sets_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_binding_sets
    ADD CONSTRAINT governed_binding_sets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: governed_capability_instances governed_capability_instances_binding_set_row_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_capability_instances
    ADD CONSTRAINT governed_capability_instances_binding_set_row_id_fkey FOREIGN KEY (binding_set_row_id) REFERENCES fleet.governed_binding_sets(id) ON DELETE CASCADE;

--
-- Name: governed_derived_telemetry_definitions governed_derived_telemetry_definitions_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.governed_derived_telemetry_definitions
    ADD CONSTRAINT governed_derived_telemetry_definitions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_active_binding_sets mission_active_binding_sets_activation_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_active_binding_sets
    ADD CONSTRAINT mission_active_binding_sets_activation_id_fkey FOREIGN KEY (activation_id) REFERENCES fleet.mission_binding_set_activations(activation_id) ON DELETE CASCADE;

--
-- Name: mission_active_binding_sets mission_active_binding_sets_activation_request_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_active_binding_sets
    ADD CONSTRAINT mission_active_binding_sets_activation_request_id_fkey FOREIGN KEY (activation_request_id) REFERENCES fleet.activation_requests(activation_request_id) ON DELETE RESTRICT;

--
-- Name: mission_active_binding_sets mission_active_binding_sets_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_active_binding_sets
    ADD CONSTRAINT mission_active_binding_sets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_binding_set_activations mission_binding_set_activations_activation_request_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_binding_set_activations
    ADD CONSTRAINT mission_binding_set_activations_activation_request_id_fkey FOREIGN KEY (activation_request_id) REFERENCES fleet.activation_requests(activation_request_id) ON DELETE RESTRICT;

--
-- Name: mission_binding_set_activations mission_binding_set_activations_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_binding_set_activations
    ADD CONSTRAINT mission_binding_set_activations_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_change_sets mission_config_change_sets_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_change_sets
    ADD CONSTRAINT mission_config_change_sets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_changes mission_config_changes_change_set_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_changes
    ADD CONSTRAINT mission_config_changes_change_set_id_fkey FOREIGN KEY (change_set_id) REFERENCES fleet.mission_config_change_sets(change_set_id) ON DELETE CASCADE;

--
-- Name: mission_config_changes mission_config_changes_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_changes
    ADD CONSTRAINT mission_config_changes_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_heads mission_config_heads_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_heads
    ADD CONSTRAINT mission_config_heads_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_ops mission_config_ops_change_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_ops
    ADD CONSTRAINT mission_config_ops_change_id_fkey FOREIGN KEY (change_id) REFERENCES fleet.mission_config_changes(change_id) ON DELETE CASCADE;

--
-- Name: mission_config_ops mission_config_ops_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_ops
    ADD CONSTRAINT mission_config_ops_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_reviews mission_config_reviews_change_set_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_reviews
    ADD CONSTRAINT mission_config_reviews_change_set_id_fkey FOREIGN KEY (change_set_id) REFERENCES fleet.mission_config_change_sets(change_set_id) ON DELETE RESTRICT;

--
-- Name: mission_config_reviews mission_config_reviews_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_reviews
    ADD CONSTRAINT mission_config_reviews_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_revision_entries mission_config_revision_entries_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_revision_entries
    ADD CONSTRAINT mission_config_revision_entries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_revision_entries mission_config_revision_entries_revision_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_revision_entries
    ADD CONSTRAINT mission_config_revision_entries_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES fleet.mission_config_revisions(revision_id) ON DELETE CASCADE;

--
-- Name: mission_config_revisions mission_config_revisions_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_config_revisions
    ADD CONSTRAINT mission_config_revisions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_generation_receipts mission_generation_receipts_activation_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_generation_receipts
    ADD CONSTRAINT mission_generation_receipts_activation_fk FOREIGN KEY (activation_id) REFERENCES fleet.mission_binding_set_activations(activation_id);

--
-- Name: mission_generation_receipts mission_generation_receipts_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_generation_receipts
    ADD CONSTRAINT mission_generation_receipts_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_model_decisions mission_model_decisions_revision_id_fkey; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_model_decisions
    ADD CONSTRAINT mission_model_decisions_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES models.mission_model_revisions(revision_id) ON DELETE RESTRICT;

--
-- Name: mission_source_endpoints mission_source_endpoints_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_source_endpoints
    ADD CONSTRAINT mission_source_endpoints_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_source_endpoints mission_source_endpoints_spacecraft_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_source_endpoints
    ADD CONSTRAINT mission_source_endpoints_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES fleet.mission_spacecraft(organization_id, mission_id, spacecraft_id);

--
-- Name: mission_spacecraft mission_spacecraft_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_spacecraft
    ADD CONSTRAINT mission_spacecraft_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_spacecraft_types mission_spacecraft_types_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.mission_spacecraft_types
    ADD CONSTRAINT mission_spacecraft_types_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: spacecraft_config_overrides spacecraft_config_overrides_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_config_overrides
    ADD CONSTRAINT spacecraft_config_overrides_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: spacecraft_configuration_artifacts spacecraft_configuration_artifacts_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_configuration_artifacts
    ADD CONSTRAINT spacecraft_configuration_artifacts_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: spacecraft_configuration_assignments spacecraft_configuration_assignments_artifact_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_configuration_assignments
    ADD CONSTRAINT spacecraft_configuration_assignments_artifact_fk FOREIGN KEY (organization_id, mission_id, artifact_sha256) REFERENCES fleet.spacecraft_configuration_artifacts(organization_id, mission_id, sha256);

--
-- Name: spacecraft_configuration_assignments spacecraft_configuration_assignments_spacecraft_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_configuration_assignments
    ADD CONSTRAINT spacecraft_configuration_assignments_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES fleet.mission_spacecraft(organization_id, mission_id, spacecraft_id);

--
-- Name: spacecraft_configuration_heads spacecraft_configuration_heads_assignment_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_configuration_heads
    ADD CONSTRAINT spacecraft_configuration_heads_assignment_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id, configuration_revision_id) REFERENCES fleet.spacecraft_configuration_assignments(organization_id, mission_id, spacecraft_id, configuration_revision_id);

--
-- Name: spacecraft_configuration_review_members spacecraft_configuration_review_members_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_configuration_review_members
    ADD CONSTRAINT spacecraft_configuration_review_members_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: spacecraft_configuration_reviews spacecraft_configuration_reviews_org_mission_fk; Type: FK CONSTRAINT; Schema: fleet; Owner: -
--

ALTER TABLE ONLY fleet.spacecraft_configuration_reviews
    ADD CONSTRAINT spacecraft_configuration_reviews_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- PostgreSQL database dump complete
--

--
-- Foreign keys of earlier areas' tables onto this area's tables
--

ALTER TABLE ONLY models.mission_model_authored_versions
    ADD CONSTRAINT mission_model_authored_versions_change_set_fk FOREIGN KEY (organization_id, mission_id, change_set_id) REFERENCES fleet.mission_config_change_sets(organization_id, mission_id, change_set_id);

ALTER TABLE ONLY models.mission_model_authored_versions
    ADD CONSTRAINT mission_model_authored_versions_revision_fk FOREIGN KEY (mission_id, revision_number) REFERENCES fleet.mission_config_revisions(mission_id, revision_number) DEFERRABLE INITIALLY DEFERRED;

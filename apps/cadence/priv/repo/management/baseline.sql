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
-- Name: management; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA management;

--
-- Name: cadence_authored_version_applied(); Type: FUNCTION; Schema: management; Owner: -
--

CREATE FUNCTION management.cadence_authored_version_applied() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM management.mission_config_change_sets s
    WHERE s.change_set_id = NEW.change_set_id
      AND s.organization_id = NEW.organization_id
      AND s.mission_id = NEW.mission_id
      AND s.lane = 'monitoring'
      AND s.state = 'applied'
      AND s.applied_revision_number = NEW.revision_number
  ) THEN
    RAISE EXCEPTION 'authored version % of mission % is not its applied monitoring set''s revision',
      NEW.version, NEW.mission_id
      USING ERRCODE = 'check_violation',
            CONSTRAINT = 'mission_model_authored_versions_applied';
  END IF;
  RETURN NULL;
END;
$$;

--
-- Name: cadence_model_revision_withdrawn_terminal(); Type: FUNCTION; Schema: management; Owner: -
--

CREATE FUNCTION management.cadence_model_revision_withdrawn_terminal() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF OLD.status = 'withdrawn' AND NEW.status IS DISTINCT FROM 'withdrawn' THEN
    RAISE EXCEPTION 'mission model revision % was withdrawn; withdrawn is terminal', OLD.revision_id
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;

--
-- Name: cadence_provider_delivery_terminal(); Type: FUNCTION; Schema: management; Owner: -
--

CREATE FUNCTION management.cadence_provider_delivery_terminal() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION 'provider delivery credential records cannot be removed or changed after revocation or retirement'
    USING ERRCODE = 'check_violation';
END;
$$;

--
-- Name: governed_binding_insert_only(); Type: FUNCTION; Schema: management; Owner: -
--

CREATE FUNCTION management.governed_binding_insert_only() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION '% is insert-only (#447)', TG_TABLE_NAME;
END;
$$;

--
-- Name: governed_binding_set_storage_immutable(); Type: FUNCTION; Schema: management; Owner: -
--

CREATE FUNCTION management.governed_binding_set_storage_immutable() RETURNS trigger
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

--
-- Name: governed_packet_definition_field_fill_only(); Type: FUNCTION; Schema: management; Owner: -
--

CREATE FUNCTION management.governed_packet_definition_field_fill_only() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.packet_definition_row_id IS DISTINCT FROM OLD.packet_definition_row_id
     OR NEW.field_id IS DISTINCT FROM OLD.field_id
     OR NEW.name IS DISTINCT FROM OLD.name
     OR NEW.offset_bits IS DISTINCT FROM OLD.offset_bits
     OR NEW.size_bits IS DISTINCT FROM OLD.size_bits
     OR NEW.data_type IS DISTINCT FROM OLD.data_type
     OR NEW.byte_order IS DISTINCT FROM OLD.byte_order
     OR NEW.engineering_unit IS DISTINCT FROM OLD.engineering_unit
     OR NEW.inserted_at IS DISTINCT FROM OLD.inserted_at
     OR (OLD.parameter_id IS NOT NULL AND NEW.parameter_id IS DISTINCT FROM OLD.parameter_id)
     OR (OLD.qualified_name IS NOT NULL AND NEW.qualified_name IS DISTINCT FROM OLD.qualified_name)
  THEN
    RAISE EXCEPTION 'governed_packet_definition_fields is immutable under its key except the #73 identity fill (#534)';
  END IF;
  RETURN NEW;
END;
$$;

--
-- Name: governed_packet_definition_immutable(); Type: FUNCTION; Schema: management; Owner: -
--

CREATE FUNCTION management.governed_packet_definition_immutable() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION '% is immutable under its key (#534)', TG_TABLE_NAME;
END;
$$;

--
-- Name: governed_packet_definition_no_truncate(); Type: FUNCTION; Schema: management; Owner: -
--

CREATE FUNCTION management.governed_packet_definition_no_truncate() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION '% is immutable under its key (#534): TRUNCATE refused', TG_TABLE_NAME;
END;
$$;

--
-- Name: mission_model_composition_immutable(); Type: FUNCTION; Schema: management; Owner: -
--

CREATE FUNCTION management.mission_model_composition_immutable() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION '% is immutable (#541)', TG_TABLE_NAME;
END;
$$;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: activation_change_set_spacecraft; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.activation_change_set_spacecraft (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    change_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision integer NOT NULL,
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C"
);

--
-- Name: activation_decisions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.activation_decisions (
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
-- Name: activation_fleet_entries; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.activation_fleet_entries (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    entry_sha256 character varying(255) NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    entry jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: activation_fleet_members; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.activation_fleet_members (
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
-- Name: activation_fleets; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.activation_fleets (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_sha256 character varying(255) NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C",
    spacecraft_count integer NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: activation_requests; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.activation_requests (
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
-- Name: application_installation_events; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.application_installation_events (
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
-- Name: application_installations; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.application_installations (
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
-- Name: application_packet_binding_configurations; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.application_packet_binding_configurations (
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
-- Name: application_packet_binding_resources; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.application_packet_binding_resources (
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
-- Name: application_packet_bindings; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.application_packet_bindings (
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
-- Name: automation_grant_decisions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.automation_grant_decisions (
    automation_grant_decision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    automation_grant_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    decision character varying(255) NOT NULL,
    actor_kind character varying(255) NOT NULL,
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    reason text,
    decided_at timestamp without time zone NOT NULL,
    digest character varying(255),
    previous_digest character varying(255),
    policy_document jsonb,
    separated_from character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    admin_mode boolean DEFAULT false NOT NULL,
    CONSTRAINT automation_grant_decisions_decision CHECK ((decision IN ('proposed', 'not_required', 'approved', 'rejected', 'revoked', 'narrowed', 'withdrawn', 'suspended', 'resumed')))
);

--
-- Name: automation_grant_operations; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.automation_grant_operations (
    automation_grant_operation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    operation_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    automation_grant_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    action character varying(255) NOT NULL,
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    request_sha256 character varying(255) NOT NULL,
    response_status integer NOT NULL,
    response_document jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: automation_grants; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.automation_grants (
    automation_grant_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    service_identity_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_policy_version integer NOT NULL,
    allowed_actions character varying(255)[] NOT NULL,
    maximum_horizon_seconds integer NOT NULL,
    maximum_contacts integer NOT NULL,
    maximum_estimated_cost_micros bigint,
    currency character varying(255),
    maximum_execution_concurrency integer NOT NULL,
    valid_from timestamp without time zone,
    valid_until timestamp without time zone,
    lifecycle_state character varying(255) NOT NULL,
    approved_by character varying(255),
    approved_at timestamp without time zone,
    approval_reason text NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    revoked_by character varying(255),
    revoked_at timestamp without time zone,
    revocation_reason text DEFAULT ''::text NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    validity_seconds integer,
    proposed_by character varying(255),
    proposed_at timestamp without time zone,
    proposal_expires_at timestamp without time zone,
    rejected_by character varying(255),
    rejected_at timestamp without time zone,
    rejection_reason character varying(255),
    withdrawn_by character varying(255),
    withdrawn_at timestamp without time zone,
    replaces_grant_id character varying(255) COLLATE pg_catalog."C",
    approval_policy jsonb,
    suspended_by character varying(255),
    suspended_at timestamp without time zone,
    suspension_revision character varying(255),
    suspension_level character varying(255),
    resumed_by character varying(255),
    resumed_at timestamp without time zone,
    CONSTRAINT automation_grants_bounds_positive CHECK (((maximum_horizon_seconds > 0) AND (maximum_contacts > 0) AND (maximum_execution_concurrency > 0) AND ((maximum_estimated_cost_micros IS NULL) OR (maximum_estimated_cost_micros >= 0)))),
    CONSTRAINT automation_grants_cost_currency_check CHECK (((maximum_estimated_cost_micros IS NULL) = (currency IS NULL))),
    CONSTRAINT automation_grants_policy_version_positive CHECK ((fleet_planning_policy_version > 0)),
    CONSTRAINT automation_grants_state_check CHECK ((lifecycle_state IN ('proposed', 'active', 'suspended', 'rejected', 'revoked', 'withdrawn'))),
    CONSTRAINT automation_grants_state_shape CHECK (((proposed_by IS NOT NULL) AND (proposed_at IS NOT NULL) AND (proposal_expires_at IS NOT NULL) AND (validity_seconds > 0) AND ((((lifecycle_state)::text = 'proposed'::text) AND (approved_by IS NULL) AND (approved_at IS NULL) AND (valid_from IS NULL) AND (revoked_by IS NULL) AND (rejected_by IS NULL) AND (withdrawn_by IS NULL)) OR (((lifecycle_state)::text = 'active'::text) AND (approved_by IS NOT NULL) AND (approved_at IS NOT NULL) AND (valid_from IS NOT NULL) AND (revoked_by IS NULL) AND (revoked_at IS NULL) AND (rejected_by IS NULL) AND (withdrawn_by IS NULL)) OR (((lifecycle_state)::text = 'suspended'::text) AND (approved_by IS NOT NULL) AND (approved_at IS NOT NULL) AND (valid_from IS NOT NULL) AND (suspended_by IS NOT NULL) AND (suspended_at IS NOT NULL) AND (revoked_by IS NULL) AND (revoked_at IS NULL) AND (rejected_by IS NULL) AND (withdrawn_by IS NULL)) OR (((lifecycle_state)::text = 'revoked'::text) AND (approved_by IS NOT NULL) AND (valid_from IS NOT NULL) AND (revoked_by IS NOT NULL) AND (revoked_at IS NOT NULL)) OR (((lifecycle_state)::text = 'rejected'::text) AND (approved_by IS NULL) AND (rejected_by IS NOT NULL) AND (rejected_at IS NOT NULL) AND (COALESCE(TRIM(BOTH FROM rejection_reason), ''::text) <> ''::text)) OR (((lifecycle_state)::text = 'withdrawn'::text) AND (approved_by IS NULL) AND (withdrawn_by IS NOT NULL) AND (withdrawn_at IS NOT NULL))))),
    CONSTRAINT automation_grants_validity_check CHECK ((((valid_from IS NULL) AND (valid_until IS NULL)) OR ((valid_from IS NOT NULL) AND (valid_until IS NOT NULL) AND (valid_from < valid_until))))
);

--
-- Name: catalog_artifacts; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.catalog_artifacts (
    artifact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    catalog_database_id character varying(255) COLLATE pg_catalog."C",
    catalog_family character varying(255) NOT NULL,
    artifact_name character varying(255) NOT NULL,
    format_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    format_version character varying(255),
    media_type character varying(255),
    source_artifact jsonb NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    uploaded_by jsonb DEFAULT '{}'::jsonb NOT NULL,
    uploaded_at timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: catalog_databases; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.catalog_databases (
    catalog_database_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    name character varying(255) NOT NULL,
    slug character varying(255) NOT NULL COLLATE pg_catalog."C",
    description character varying(255),
    catalog_family character varying(255) NOT NULL,
    default_importer_key character varying(255) COLLATE pg_catalog."C",
    created_by jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: catalog_import_runs; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.catalog_import_runs (
    import_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    catalog_database_id character varying(255) COLLATE pg_catalog."C",
    artifact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    catalog_family character varying(255) NOT NULL,
    importer_key character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    imported_definition_count integer DEFAULT 0 NOT NULL,
    diagnostics jsonb DEFAULT '{"items": []}'::jsonb NOT NULL,
    result_document jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    failure_reason jsonb,
    requested_by jsonb DEFAULT '{}'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL,
    importer_version integer DEFAULT 1 NOT NULL
);

--
-- Name: catalog_revisions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.catalog_revisions (
    catalog_revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    catalog_database_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision_number integer NOT NULL,
    revision_label character varying(255) NOT NULL,
    catalog_family character varying(255) NOT NULL,
    artifact_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    import_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    content_sha256 character varying(255) NOT NULL,
    created_by jsonb DEFAULT '{}'::jsonb NOT NULL,
    notes character varying(255),
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    mission_model_layer_id character varying(255) COLLATE pg_catalog."C",
    mission_model_revision_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: comms_routing_rule_events; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.comms_routing_rule_events (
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
-- Name: comms_routing_rules; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.comms_routing_rules (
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
-- Name: comms_routing_rules_id_seq; Type: SEQUENCE; Schema: management; Owner: -
--

CREATE SEQUENCE management.comms_routing_rules_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: comms_routing_rules_id_seq; Type: SEQUENCE OWNED BY; Schema: management; Owner: -
--

ALTER SEQUENCE management.comms_routing_rules_id_seq OWNED BY management.comms_routing_rules.id;

--
-- Name: comms_transports; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.comms_transports (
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
-- Name: contact_link_assignments; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_link_assignments (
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
-- Name: contact_opportunity_snapshots; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_opportunity_snapshots (
    contact_opportunity_snapshot_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_planning_search_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_version integer NOT NULL,
    provider_opportunity_ref character varying(255) NOT NULL,
    starts_at timestamp without time zone NOT NULL,
    ends_at timestamp without time zone NOT NULL,
    expires_at timestamp without time zone NOT NULL,
    availability character varying(255) NOT NULL,
    estimated_capacity_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    synthetic boolean DEFAULT false NOT NULL,
    normalized_opportunity_document jsonb NOT NULL,
    evaluation_document jsonb NOT NULL,
    eligible boolean NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    captured_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_opportunity_snapshots_time_check CHECK ((starts_at < ends_at))
);

--
-- Name: contact_path_templates; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_path_templates (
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
-- Name: contact_plan_approvals; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_plan_approvals (
    contact_plan_approval_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_version integer NOT NULL,
    decision character varying(255) NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    reason text,
    actor_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    actor_document jsonb NOT NULL,
    decided_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    actor_kind character varying(255) DEFAULT 'user'::character varying NOT NULL,
    automation_grant_id character varying(255) COLLATE pg_catalog."C",
    automation_grant_content_sha256 character varying(255),
    exceptions_document jsonb[] DEFAULT ARRAY[]::jsonb[] NOT NULL,
    policy_document jsonb,
    separated_from text[] DEFAULT ARRAY[]::text[] NOT NULL,
    skipped_document jsonb[],
    CONSTRAINT contact_plan_approvals_actor_kind_check CHECK ((actor_kind IN ('user', 'service'))),
    CONSTRAINT contact_plan_approvals_automation_shape CHECK (((((actor_kind)::text = 'user'::text) AND (automation_grant_id IS NULL) AND (automation_grant_content_sha256 IS NULL)) OR (((actor_kind)::text = 'service'::text) AND (automation_grant_id IS NOT NULL) AND (automation_grant_content_sha256 IS NOT NULL)))),
    CONSTRAINT contact_plan_approvals_decision_check CHECK ((decision IN ('approved', 'rejected')))
);

--
-- Name: contact_plan_opportunity_refs; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_plan_opportunity_refs (
    contact_plan_opportunity_ref_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_version integer NOT NULL,
    contact_opportunity_snapshot_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    disposition character varying(255) NOT NULL,
    selection_order integer NOT NULL,
    reason_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT contact_plan_opportunity_refs_disposition_check CHECK ((disposition IN ('selected', 'locked', 'rejected'))),
    CONSTRAINT contact_plan_opportunity_refs_order_check CHECK ((selection_order >= 0))
);

--
-- Name: contact_plan_requirement_refs; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_plan_requirement_refs (
    contact_plan_requirement_ref_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_version integer NOT NULL,
    contact_requirement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_version integer NOT NULL
);

--
-- Name: contact_plan_run_refs; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_plan_run_refs (
    contact_plan_run_ref_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_version integer NOT NULL,
    contact_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C"
);

--
-- Name: contact_plan_versions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_plan_versions (
    contact_plan_version_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    requirement_refs_document jsonb NOT NULL,
    planning_run_refs_document jsonb NOT NULL,
    selected_snapshot_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    rejected_snapshot_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    coverage_document jsonb NOT NULL,
    conflict_document jsonb NOT NULL,
    unsatisfied_document jsonb NOT NULL,
    policy_snapshot_document jsonb NOT NULL,
    rationale text DEFAULT ''::text NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    created_at timestamp without time zone NOT NULL,
    locked_snapshot_ids character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
    CONSTRAINT contact_plan_versions_positive CHECK ((version > 0))
);

--
-- Name: contact_planning_runs; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_planning_runs (
    contact_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    requested_by character varying(255) NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone,
    summary_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_planning_runs_state_check CHECK ((lifecycle_state IN ('running', 'completed', 'partial', 'failed')))
);

--
-- Name: contact_planning_searches; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_planning_searches (
    contact_planning_search_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_planning_run_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    route_key text NOT NULL COLLATE pg_catalog."C",
    route_order integer NOT NULL,
    provider_id character varying(255) COLLATE pg_catalog."C",
    provider_version integer,
    provider_account_id character varying(255) COLLATE pg_catalog."C",
    provider_account_version integer,
    provider_account_grant_id character varying(255) COLLATE pg_catalog."C",
    provider_account_grant_version integer,
    provider_display_name character varying(255),
    outcome character varying(255) NOT NULL,
    opportunity_count integer DEFAULT 0 NOT NULL,
    route_binding_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    readiness_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    error_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    started_at timestamp without time zone NOT NULL,
    completed_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_planning_searches_counts_check CHECK (((route_order >= 0) AND (opportunity_count >= 0))),
    CONSTRAINT contact_planning_searches_outcome_check CHECK ((outcome IN ('succeeded_with_results', 'succeeded_without_results', 'not_ready', 'excluded_by_requirement', 'failed')))
);

--
-- Name: contact_plans; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_plans (
    contact_plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    current_version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    lifecycle_changed_by character varying(255) NOT NULL,
    lifecycle_changed_at timestamp without time zone NOT NULL,
    lifecycle_reason text DEFAULT ''::text NOT NULL,
    approved_version integer,
    approved_at timestamp without time zone,
    approved_by character varying(255),
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    operation_id character varying(255) COLLATE pg_catalog."C",
    CONSTRAINT contact_plans_approval_shape CHECK ((((approved_version IS NULL) AND (approved_at IS NULL) AND (approved_by IS NULL)) OR ((approved_version IS NOT NULL) AND (approved_at IS NOT NULL) AND (approved_by IS NOT NULL)))),
    CONSTRAINT contact_plans_state_check CHECK ((lifecycle_state IN ('draft', 'pending_approval', 'approved', 'executing', 'partially_reserved', 'reserved', 'failed', 'canceled', 'superseded', 'windows_closed'))),
    CONSTRAINT contact_plans_versions_positive CHECK (((current_version > 0) AND ((approved_version IS NULL) OR (approved_version > 0))))
);

--
-- Name: contact_provider_profiles; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_provider_profiles (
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
-- Name: contact_requirement_occurrences; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_requirement_occurrences (
    contact_requirement_occurrence_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_template_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_template_version integer NOT NULL,
    occurrence_at timestamp without time zone NOT NULL,
    generation_state character varying(255) NOT NULL,
    generated_contact_requirement_id character varying(255) COLLATE pg_catalog."C",
    generated_contact_requirement_version integer,
    error_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    materialized_by character varying(255) NOT NULL,
    materialized_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    CONSTRAINT contact_requirement_occurrences_generated_binding_check CHECK ((((generation_state)::text <> 'generated'::text) OR ((generated_contact_requirement_id IS NOT NULL) AND (generated_contact_requirement_version IS NOT NULL)))),
    CONSTRAINT contact_requirement_occurrences_state_check CHECK ((generation_state IN ('materializing', 'generated', 'failed'))),
    CONSTRAINT contact_requirement_occurrences_version_positive CHECK (((contact_requirement_template_version > 0) AND ((generated_contact_requirement_version IS NULL) OR (generated_contact_requirement_version > 0))))
);

--
-- Name: contact_requirement_template_versions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_requirement_template_versions (
    contact_requirement_template_version_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_template_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    spacecraft_id character varying(255) COLLATE pg_catalog."C",
    schedule_document jsonb NOT NULL,
    requirement_document jsonb NOT NULL,
    catch_up_policy_document jsonb NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    created_at timestamp without time zone NOT NULL,
    name text NOT NULL,
    target_document jsonb NOT NULL,
    CONSTRAINT contact_requirement_template_versions_version_positive CHECK ((version > 0))
);

--
-- Name: contact_requirement_templates; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_requirement_templates (
    contact_requirement_template_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    current_version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    lifecycle_changed_by character varying(255) NOT NULL,
    lifecycle_changed_at timestamp without time zone NOT NULL,
    lifecycle_reason text DEFAULT ''::text NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_requirement_templates_current_version_positive CHECK ((current_version > 0)),
    CONSTRAINT contact_requirement_templates_lifecycle_state_check CHECK ((lifecycle_state IN ('active', 'paused', 'closed')))
);

--
-- Name: contact_requirement_versions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_requirement_versions (
    contact_requirement_version_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    contact_requirement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    service_direction character varying(255) NOT NULL,
    contact_intent character varying(255) NOT NULL,
    earliest_start timestamp without time zone NOT NULL,
    latest_end timestamp without time zone NOT NULL,
    success_measure character varying(255) NOT NULL,
    minimum_duration_seconds integer,
    preferred_duration_seconds integer,
    minimum_data_volume_bytes bigint,
    contact_count integer DEFAULT 1 NOT NULL,
    minimum_separation_seconds integer DEFAULT 0 NOT NULL,
    priority character varying(255) DEFAULT 'routine'::character varying NOT NULL,
    provider_constraints_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    station_constraints_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    policy_constraints_document jsonb DEFAULT '{}'::jsonb NOT NULL,
    approval_policy_document jsonb DEFAULT '{"mode": "manual"}'::jsonb NOT NULL,
    rationale text DEFAULT ''::text NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    created_at timestamp without time zone NOT NULL,
    max_gap_seconds integer,
    CONSTRAINT contact_requirement_versions_direction_check CHECK ((service_direction IN ('downlink', 'uplink', 'bidirectional', 'tracking'))),
    CONSTRAINT contact_requirement_versions_duration_order CHECK (((preferred_duration_seconds IS NULL) OR (minimum_duration_seconds IS NULL) OR (preferred_duration_seconds >= minimum_duration_seconds))),
    CONSTRAINT contact_requirement_versions_positive_values CHECK (((version > 0) AND (contact_count > 0) AND (minimum_separation_seconds >= 0) AND ((minimum_duration_seconds IS NULL) OR (minimum_duration_seconds > 0)) AND ((preferred_duration_seconds IS NULL) OR (preferred_duration_seconds > 0)) AND ((minimum_data_volume_bytes IS NULL) OR (minimum_data_volume_bytes > 0)))),
    CONSTRAINT contact_requirement_versions_priority_check CHECK ((priority IN ('routine', 'high', 'critical'))),
    CONSTRAINT contact_requirement_versions_success_measure_check CHECK (((success_measure IN ('any_contact', 'minimum_duration', 'minimum_data_volume', 'contact_count')) AND (((success_measure)::text <> 'minimum_duration'::text) OR (minimum_duration_seconds IS NOT NULL)) AND (((success_measure)::text <> 'minimum_data_volume'::text) OR (minimum_data_volume_bytes IS NOT NULL)))),
    CONSTRAINT contact_requirement_versions_time_range CHECK ((earliest_start < latest_end))
);

--
-- Name: contact_requirements; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_requirements (
    contact_requirement_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    current_version integer NOT NULL,
    lifecycle_state character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    lifecycle_changed_by character varying(255) NOT NULL,
    lifecycle_changed_at timestamp without time zone NOT NULL,
    lifecycle_reason text DEFAULT ''::text NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT contact_requirements_current_version_positive CHECK ((current_version > 0)),
    CONSTRAINT contact_requirements_lifecycle_state_check CHECK ((lifecycle_state IN ('active', 'closed', 'canceled')))
);

--
-- Name: contact_transport_profiles; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.contact_transport_profiles (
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
-- Name: dashboard_deployments; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.dashboard_deployments (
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
-- Name: dashboard_investigation_presets; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.dashboard_investigation_presets (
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
-- Name: dashboard_library_items; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.dashboard_library_items (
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
-- Name: dashboard_library_versions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.dashboard_library_versions (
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
-- Name: dashboard_lifecycle_events; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.dashboard_lifecycle_events (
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
-- Name: dashboard_playlists; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.dashboard_playlists (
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
-- Name: dashboard_shares; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.dashboard_shares (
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
-- Name: dashboard_snapshots; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.dashboard_snapshots (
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
-- Name: dashboard_user_preferences; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.dashboard_user_preferences (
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
-- Name: dashboard_versions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.dashboard_versions (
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
-- Name: dashboards; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.dashboards (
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
-- Name: data_source_binding_events; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.data_source_binding_events (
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
-- Name: data_source_bindings; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.data_source_bindings (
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
-- Name: data_source_credential_events; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.data_source_credential_events (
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
-- Name: data_source_credential_references; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.data_source_credential_references (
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
-- Name: data_source_definition_events; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.data_source_definition_events (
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
-- Name: data_source_definitions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.data_source_definitions (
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
-- Name: fleet_planning_policies; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.fleet_planning_policies (
    fleet_planning_policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    current_version integer NOT NULL,
    active_version integer,
    lifecycle_state character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    lifecycle_changed_by character varying(255) NOT NULL,
    lifecycle_changed_at timestamp without time zone NOT NULL,
    lifecycle_reason text DEFAULT ''::text NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL,
    CONSTRAINT fleet_planning_policies_lifecycle_state_check CHECK ((lifecycle_state IN ('draft', 'active', 'retired'))),
    CONSTRAINT fleet_planning_policies_versions_positive CHECK (((current_version > 0) AND ((active_version IS NULL) OR (active_version > 0))))
);

--
-- Name: fleet_planning_policy_approvals; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.fleet_planning_policy_approvals (
    fleet_planning_policy_approval_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_policy_version integer NOT NULL,
    decision character varying(255) NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    reason text NOT NULL,
    actor_user_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    actor_document jsonb NOT NULL,
    decided_at timestamp without time zone NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    policy_document jsonb,
    CONSTRAINT fleet_planning_policy_approvals_decision_check CHECK ((decision IN ('approved', 'rejected'))),
    CONSTRAINT fleet_planning_policy_approvals_version_positive CHECK ((fleet_planning_policy_version > 0))
);

--
-- Name: fleet_planning_policy_versions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.fleet_planning_policy_versions (
    fleet_planning_policy_version_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    fleet_planning_policy_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    horizon_document jsonb NOT NULL,
    scoring_document jsonb NOT NULL,
    resource_policy_document jsonb NOT NULL,
    budget_quota_document jsonb NOT NULL,
    redundancy_document jsonb NOT NULL,
    automation_repair_document jsonb NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    created_by character varying(255) NOT NULL,
    created_at timestamp without time zone NOT NULL,
    reason text,
    CONSTRAINT fleet_planning_policy_versions_version_positive CHECK ((version > 0))
);

--
-- Name: governed_binding_artifacts; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.governed_binding_artifacts (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    artifact_sha256 character varying(255) NOT NULL COLLATE pg_catalog."C",
    template jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: governed_binding_rules; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.governed_binding_rules (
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
-- Name: governed_binding_rules_id_seq; Type: SEQUENCE; Schema: management; Owner: -
--

CREATE SEQUENCE management.governed_binding_rules_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_binding_rules_id_seq; Type: SEQUENCE OWNED BY; Schema: management; Owner: -
--

ALTER SEQUENCE management.governed_binding_rules_id_seq OWNED BY management.governed_binding_rules.id;

--
-- Name: governed_binding_set_members; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.governed_binding_set_members (
    id bigint NOT NULL,
    binding_set_row_id bigint NOT NULL,
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    artifact_sha256 character varying(255) NOT NULL COLLATE pg_catalog."C",
    source_endpoint_ref character varying(255) COLLATE pg_catalog."C",
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: governed_binding_set_members_id_seq; Type: SEQUENCE; Schema: management; Owner: -
--

CREATE SEQUENCE management.governed_binding_set_members_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_binding_set_members_id_seq; Type: SEQUENCE OWNED BY; Schema: management; Owner: -
--

ALTER SEQUENCE management.governed_binding_set_members_id_seq OWNED BY management.governed_binding_set_members.id;

--
-- Name: governed_binding_sets; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.governed_binding_sets (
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
-- Name: governed_binding_sets_id_seq; Type: SEQUENCE; Schema: management; Owner: -
--

CREATE SEQUENCE management.governed_binding_sets_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_binding_sets_id_seq; Type: SEQUENCE OWNED BY; Schema: management; Owner: -
--

ALTER SEQUENCE management.governed_binding_sets_id_seq OWNED BY management.governed_binding_sets.id;

--
-- Name: governed_capability_instances; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.governed_capability_instances (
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
-- Name: governed_capability_instances_id_seq; Type: SEQUENCE; Schema: management; Owner: -
--

CREATE SEQUENCE management.governed_capability_instances_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_capability_instances_id_seq; Type: SEQUENCE OWNED BY; Schema: management; Owner: -
--

ALTER SEQUENCE management.governed_capability_instances_id_seq OWNED BY management.governed_capability_instances.id;

--
-- Name: governed_derived_telemetry_definitions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.governed_derived_telemetry_definitions (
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
-- Name: governed_derived_telemetry_definitions_id_seq; Type: SEQUENCE; Schema: management; Owner: -
--

CREATE SEQUENCE management.governed_derived_telemetry_definitions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_derived_telemetry_definitions_id_seq; Type: SEQUENCE OWNED BY; Schema: management; Owner: -
--

ALTER SEQUENCE management.governed_derived_telemetry_definitions_id_seq OWNED BY management.governed_derived_telemetry_definitions.id;

--
-- Name: governed_packet_definition_fields; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.governed_packet_definition_fields (
    id bigint NOT NULL,
    packet_definition_row_id bigint NOT NULL,
    field_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    name character varying(255) NOT NULL,
    offset_bits integer NOT NULL,
    size_bits integer NOT NULL,
    data_type character varying(255) NOT NULL,
    byte_order character varying(255) NOT NULL,
    engineering_unit character varying(255),
    inserted_at timestamp without time zone NOT NULL,
    parameter_id text COLLATE pg_catalog."C",
    qualified_name text
);

--
-- Name: governed_packet_definition_fields_id_seq; Type: SEQUENCE; Schema: management; Owner: -
--

CREATE SEQUENCE management.governed_packet_definition_fields_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_packet_definition_fields_id_seq; Type: SEQUENCE OWNED BY; Schema: management; Owner: -
--

ALTER SEQUENCE management.governed_packet_definition_fields_id_seq OWNED BY management.governed_packet_definition_fields.id;

--
-- Name: governed_packet_definitions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.governed_packet_definitions (
    id bigint NOT NULL,
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_definition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    packet_name character varying(255) NOT NULL,
    apid integer NOT NULL,
    version integer NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    organization_id character varying(255) COLLATE pg_catalog."C"
);

--
-- Name: governed_packet_definitions_id_seq; Type: SEQUENCE; Schema: management; Owner: -
--

CREATE SEQUENCE management.governed_packet_definitions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_packet_definitions_id_seq; Type: SEQUENCE OWNED BY; Schema: management; Owner: -
--

ALTER SEQUENCE management.governed_packet_definitions_id_seq OWNED BY management.governed_packet_definitions.id;

--
-- Name: ground_station_availability_windows; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.ground_station_availability_windows (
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
-- Name: ground_stations; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.ground_stations (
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
-- Name: mission_config_change_sets; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_config_change_sets (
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
-- Name: mission_config_changes; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_config_changes (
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
-- Name: mission_config_heads; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_config_heads (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision_number integer NOT NULL,
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: mission_config_ops; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_config_ops (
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
-- Name: mission_config_reviews; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_config_reviews (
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
-- Name: mission_config_revision_entries; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_config_revision_entries (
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
-- Name: mission_config_revisions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_config_revisions (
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
-- Name: mission_model_authored_versions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_authored_versions (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    version integer NOT NULL,
    layer_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    change_set_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision_number integer NOT NULL,
    approval character varying(255) NOT NULL COLLATE pg_catalog."C",
    decided_at timestamp without time zone NOT NULL,
    CONSTRAINT mission_model_authored_versions_approval CHECK ((approval IN ('reviewed', 'direct'))),
    CONSTRAINT mission_model_authored_versions_positive CHECK ((version > 0))
);

--
-- Name: mission_model_comparison_reports; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_comparison_reports (
    comparison_report_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    candidate_revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    baseline_revision_id character varying(255) COLLATE pg_catalog."C",
    binding_set_id character varying(255) COLLATE pg_catalog."C",
    binding_set_version integer,
    status character varying(255) NOT NULL,
    risk character varying(255) NOT NULL,
    report_sha256 character varying(255) NOT NULL,
    report jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT mission_model_comparison_reports_binding_set_pair CHECK (((binding_set_id IS NULL) = (binding_set_version IS NULL)))
);

--
-- Name: mission_model_composition_layers; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_composition_layers (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    composition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    layer_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mount character varying(255) NOT NULL,
    "position" integer NOT NULL,
    CONSTRAINT mission_model_composition_layers_mount_check CHECK ((((mount)::text ~ '^/([A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+){0,3})?$'::text) AND ((mount)::text !~ '(^|/)\.{1,2}(/|$)'::text))),
    CONSTRAINT mission_model_composition_layers_position_check CHECK ((("position" >= 0) AND ("position" <= 7)))
);

--
-- Name: mission_model_composition_numbers; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_composition_numbers (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    composition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    number integer NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT mission_model_composition_numbers_positive CHECK ((number > 0))
);

--
-- Name: mission_model_compositions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_compositions (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    composition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    created_by jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: mission_model_decisions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_decisions (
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
-- Name: mission_model_diagnostics; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_diagnostics (
    diagnostic_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    plan_id character varying(255) COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    code character varying(255) NOT NULL,
    severity character varying(255) NOT NULL,
    stage character varying(255) NOT NULL,
    target character varying(255),
    semantic_id character varying(255) COLLATE pg_catalog."C",
    support character varying(255),
    diagnostic_document jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: mission_model_effective_revisions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_effective_revisions (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    composition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    authored_head character varying(255),
    compiler_version character varying(255) NOT NULL,
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: mission_model_layers; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_layers (
    layer_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    layer_kind character varying(255) NOT NULL,
    status character varying(255) NOT NULL,
    version integer NOT NULL,
    name character varying(255) NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    declaration_count integer DEFAULT 0 NOT NULL,
    source_document jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    layer_document jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: mission_model_qualification_cases; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_qualification_cases (
    qualification_case_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    name character varying(255) NOT NULL,
    status character varying(255) NOT NULL,
    input_term bytea NOT NULL,
    expected_result_sha256 character varying(255),
    approved_by jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    approved_at timestamp without time zone NOT NULL,
    metadata jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    updated_at timestamp without time zone NOT NULL
);

--
-- Name: mission_model_revision_layers; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_revision_layers (
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    layer_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    "position" integer NOT NULL
);

--
-- Name: mission_model_revisions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_revisions (
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    status character varying(255) NOT NULL,
    compiler_version character varying(255) NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    declaration_count integer DEFAULT 0 NOT NULL,
    diagnostic_count integer DEFAULT 0 NOT NULL,
    revision_document jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    approved_by jsonb,
    approved_at timestamp without time zone,
    rejected_by jsonb,
    rejected_at timestamp without time zone,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: mission_model_runtime_plans; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_model_runtime_plans (
    plan_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    target character varying(255) NOT NULL,
    target_contract_version character varying(255) NOT NULL,
    compiler_version character varying(255) NOT NULL,
    status character varying(255) NOT NULL,
    content_sha256 character varying(255) NOT NULL,
    plan_document jsonb DEFAULT '{"value": {}}'::jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: mission_providers; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_providers (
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
-- Name: mission_source_endpoints; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_source_endpoints (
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
-- Name: mission_spacecraft; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_spacecraft (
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
-- Name: mission_spacecraft_types; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.mission_spacecraft_types (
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
-- Name: provider_account_grants; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.provider_account_grants (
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
-- Name: provider_account_versions; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.provider_account_versions (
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
-- Name: provider_accounts; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.provider_accounts (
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
-- Name: provider_audit_entries; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.provider_audit_entries (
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
-- Name: provider_credentials; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.provider_credentials (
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
-- Name: provider_delivery_certificate_generations; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.provider_delivery_certificate_generations (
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
-- Name: provider_delivery_credentials; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.provider_delivery_credentials (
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
-- Name: spacecraft_config_overrides; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.spacecraft_config_overrides (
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
-- Name: spacecraft_configuration_artifacts; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.spacecraft_configuration_artifacts (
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
-- Name: spacecraft_configuration_assignments; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.spacecraft_configuration_assignments (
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
-- Name: spacecraft_configuration_heads; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.spacecraft_configuration_heads (
    organization_id text NOT NULL COLLATE pg_catalog."C",
    mission_id text NOT NULL COLLATE pg_catalog."C",
    spacecraft_id text NOT NULL COLLATE pg_catalog."C",
    configuration_revision_id text NOT NULL COLLATE pg_catalog."C"
);

--
-- Name: spacecraft_configuration_review_members; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.spacecraft_configuration_review_members (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    review_sha256 character varying(255) NOT NULL,
    spacecraft_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    configuration_revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    configuration_token character varying(255) NOT NULL
);

--
-- Name: spacecraft_configuration_reviews; Type: TABLE; Schema: management; Owner: -
--

CREATE TABLE management.spacecraft_configuration_reviews (
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    review_sha256 character varying(255) NOT NULL,
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    spacecraft_count integer NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: comms_routing_rules id; Type: DEFAULT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.comms_routing_rules ALTER COLUMN id SET DEFAULT nextval('management.comms_routing_rules_id_seq'::regclass);

--
-- Name: governed_binding_rules id; Type: DEFAULT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_binding_rules ALTER COLUMN id SET DEFAULT nextval('management.governed_binding_rules_id_seq'::regclass);

--
-- Name: governed_binding_set_members id; Type: DEFAULT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_binding_set_members ALTER COLUMN id SET DEFAULT nextval('management.governed_binding_set_members_id_seq'::regclass);

--
-- Name: governed_binding_sets id; Type: DEFAULT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_binding_sets ALTER COLUMN id SET DEFAULT nextval('management.governed_binding_sets_id_seq'::regclass);

--
-- Name: governed_capability_instances id; Type: DEFAULT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_capability_instances ALTER COLUMN id SET DEFAULT nextval('management.governed_capability_instances_id_seq'::regclass);

--
-- Name: governed_derived_telemetry_definitions id; Type: DEFAULT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_derived_telemetry_definitions ALTER COLUMN id SET DEFAULT nextval('management.governed_derived_telemetry_definitions_id_seq'::regclass);

--
-- Name: governed_packet_definition_fields id; Type: DEFAULT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_packet_definition_fields ALTER COLUMN id SET DEFAULT nextval('management.governed_packet_definition_fields_id_seq'::regclass);

--
-- Name: governed_packet_definitions id; Type: DEFAULT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_packet_definitions ALTER COLUMN id SET DEFAULT nextval('management.governed_packet_definitions_id_seq'::regclass);

--
-- Name: activation_change_set_spacecraft activation_change_set_spacecraft_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_change_set_spacecraft
    ADD CONSTRAINT activation_change_set_spacecraft_pkey PRIMARY KEY (mission_id, change_set_id, revision, spacecraft_id);

--
-- Name: activation_decisions activation_decisions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_decisions
    ADD CONSTRAINT activation_decisions_pkey PRIMARY KEY (activation_decision_id);

--
-- Name: activation_fleet_entries activation_fleet_entries_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_fleet_entries
    ADD CONSTRAINT activation_fleet_entries_pkey PRIMARY KEY (mission_id, entry_sha256);

--
-- Name: activation_fleet_members activation_fleet_members_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_fleet_members
    ADD CONSTRAINT activation_fleet_members_pkey PRIMARY KEY (mission_id, fleet_sha256, spacecraft_id);

--
-- Name: activation_fleets activation_fleets_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_fleets
    ADD CONSTRAINT activation_fleets_pkey PRIMARY KEY (mission_id, fleet_sha256);

--
-- Name: activation_requests activation_requests_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_requests
    ADD CONSTRAINT activation_requests_pkey PRIMARY KEY (activation_request_id);

--
-- Name: application_installation_events application_installation_events_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_installation_events
    ADD CONSTRAINT application_installation_events_pkey PRIMARY KEY (application_installation_event_id);

--
-- Name: application_installations application_installations_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_installations
    ADD CONSTRAINT application_installations_pkey PRIMARY KEY (application_installation_id);

--
-- Name: application_packet_binding_configurations application_packet_binding_configurations_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_packet_binding_configurations
    ADD CONSTRAINT application_packet_binding_configurations_pkey PRIMARY KEY (packet_binding_configuration_id);

--
-- Name: application_packet_binding_resources application_packet_binding_resources_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_packet_binding_resources
    ADD CONSTRAINT application_packet_binding_resources_pkey PRIMARY KEY (packet_binding_resource_id);

--
-- Name: application_packet_bindings application_packet_bindings_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_packet_bindings
    ADD CONSTRAINT application_packet_bindings_pkey PRIMARY KEY (packet_binding_id);

--
-- Name: automation_grant_decisions automation_grant_decisions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.automation_grant_decisions
    ADD CONSTRAINT automation_grant_decisions_pkey PRIMARY KEY (automation_grant_decision_id);

--
-- Name: automation_grant_operations automation_grant_operations_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.automation_grant_operations
    ADD CONSTRAINT automation_grant_operations_pkey PRIMARY KEY (automation_grant_operation_id);

--
-- Name: automation_grants automation_grants_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.automation_grants
    ADD CONSTRAINT automation_grants_pkey PRIMARY KEY (automation_grant_id);

--
-- Name: catalog_artifacts catalog_artifacts_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_artifacts
    ADD CONSTRAINT catalog_artifacts_pkey PRIMARY KEY (artifact_id);

--
-- Name: catalog_databases catalog_databases_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_databases
    ADD CONSTRAINT catalog_databases_pkey PRIMARY KEY (catalog_database_id);

--
-- Name: catalog_import_runs catalog_import_runs_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_import_runs
    ADD CONSTRAINT catalog_import_runs_pkey PRIMARY KEY (import_run_id);

--
-- Name: catalog_revisions catalog_revisions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_revisions
    ADD CONSTRAINT catalog_revisions_pkey PRIMARY KEY (catalog_revision_id);

--
-- Name: comms_routing_rule_events comms_routing_rule_events_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.comms_routing_rule_events
    ADD CONSTRAINT comms_routing_rule_events_pkey PRIMARY KEY (routing_rule_event_id);

--
-- Name: comms_routing_rules comms_routing_rules_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.comms_routing_rules
    ADD CONSTRAINT comms_routing_rules_pkey PRIMARY KEY (id);

--
-- Name: contact_opportunity_snapshots contact_opportunity_snapshots_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_opportunity_snapshots
    ADD CONSTRAINT contact_opportunity_snapshots_pkey PRIMARY KEY (contact_opportunity_snapshot_id);

--
-- Name: contact_plan_approvals contact_plan_approvals_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_approvals
    ADD CONSTRAINT contact_plan_approvals_pkey PRIMARY KEY (contact_plan_approval_id);

--
-- Name: contact_plan_opportunity_refs contact_plan_opportunity_refs_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_opportunity_refs
    ADD CONSTRAINT contact_plan_opportunity_refs_pkey PRIMARY KEY (contact_plan_opportunity_ref_id);

--
-- Name: contact_plan_requirement_refs contact_plan_requirement_refs_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_requirement_refs
    ADD CONSTRAINT contact_plan_requirement_refs_pkey PRIMARY KEY (contact_plan_requirement_ref_id);

--
-- Name: contact_plan_run_refs contact_plan_run_refs_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_run_refs
    ADD CONSTRAINT contact_plan_run_refs_pkey PRIMARY KEY (contact_plan_run_ref_id);

--
-- Name: contact_plan_versions contact_plan_versions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_versions
    ADD CONSTRAINT contact_plan_versions_pkey PRIMARY KEY (contact_plan_version_id);

--
-- Name: contact_plan_versions contact_plan_versions_scope_uniq; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_versions
    ADD CONSTRAINT contact_plan_versions_scope_uniq UNIQUE (organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_planning_runs contact_planning_runs_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_planning_runs
    ADD CONSTRAINT contact_planning_runs_pkey PRIMARY KEY (contact_planning_run_id);

--
-- Name: contact_planning_searches contact_planning_searches_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_planning_searches
    ADD CONSTRAINT contact_planning_searches_pkey PRIMARY KEY (contact_planning_search_id);

--
-- Name: contact_plans contact_plans_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plans
    ADD CONSTRAINT contact_plans_pkey PRIMARY KEY (contact_plan_id);

--
-- Name: contact_plans contact_plans_scope_uniq; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plans
    ADD CONSTRAINT contact_plans_scope_uniq UNIQUE (organization_id, mission_id, contact_plan_id);

--
-- Name: contact_requirement_occurrences contact_requirement_occurrences_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_occurrences
    ADD CONSTRAINT contact_requirement_occurrences_pkey PRIMARY KEY (contact_requirement_occurrence_id);

--
-- Name: contact_requirement_template_versions contact_requirement_template_versions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_template_versions
    ADD CONSTRAINT contact_requirement_template_versions_pkey PRIMARY KEY (contact_requirement_template_version_id);

--
-- Name: contact_requirement_template_versions contact_requirement_template_versions_scope_uniq; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_template_versions
    ADD CONSTRAINT contact_requirement_template_versions_scope_uniq UNIQUE (organization_id, mission_id, contact_requirement_template_id, version);

--
-- Name: contact_requirement_templates contact_requirement_templates_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_templates
    ADD CONSTRAINT contact_requirement_templates_pkey PRIMARY KEY (contact_requirement_template_id);

--
-- Name: contact_requirement_templates contact_requirement_templates_scope_uniq; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_templates
    ADD CONSTRAINT contact_requirement_templates_scope_uniq UNIQUE (organization_id, mission_id, contact_requirement_template_id);

--
-- Name: contact_requirement_versions contact_requirement_versions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_versions
    ADD CONSTRAINT contact_requirement_versions_pkey PRIMARY KEY (contact_requirement_version_id);

--
-- Name: contact_requirement_versions contact_requirement_versions_scope_uniq; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_versions
    ADD CONSTRAINT contact_requirement_versions_scope_uniq UNIQUE (organization_id, mission_id, contact_requirement_id, version);

--
-- Name: contact_requirements contact_requirements_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirements
    ADD CONSTRAINT contact_requirements_pkey PRIMARY KEY (contact_requirement_id);

--
-- Name: contact_requirements contact_requirements_scope_uniq; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirements
    ADD CONSTRAINT contact_requirements_scope_uniq UNIQUE (organization_id, mission_id, contact_requirement_id);

--
-- Name: dashboard_deployments dashboard_deployments_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_deployments
    ADD CONSTRAINT dashboard_deployments_pkey PRIMARY KEY (dashboard_deployment_id);

--
-- Name: dashboard_investigation_presets dashboard_investigation_presets_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_investigation_presets
    ADD CONSTRAINT dashboard_investigation_presets_pkey PRIMARY KEY (dashboard_investigation_preset_id);

--
-- Name: dashboard_library_items dashboard_library_items_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_library_items
    ADD CONSTRAINT dashboard_library_items_pkey PRIMARY KEY (dashboard_library_item_id);

--
-- Name: dashboard_library_versions dashboard_library_versions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_library_versions
    ADD CONSTRAINT dashboard_library_versions_pkey PRIMARY KEY (dashboard_library_version_id);

--
-- Name: dashboard_lifecycle_events dashboard_lifecycle_events_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_lifecycle_events
    ADD CONSTRAINT dashboard_lifecycle_events_pkey PRIMARY KEY (dashboard_lifecycle_event_id);

--
-- Name: dashboard_playlists dashboard_playlists_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_playlists
    ADD CONSTRAINT dashboard_playlists_pkey PRIMARY KEY (dashboard_playlist_id);

--
-- Name: dashboard_shares dashboard_shares_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_shares
    ADD CONSTRAINT dashboard_shares_pkey PRIMARY KEY (dashboard_share_id);

--
-- Name: dashboard_snapshots dashboard_snapshots_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_snapshots
    ADD CONSTRAINT dashboard_snapshots_pkey PRIMARY KEY (dashboard_snapshot_id);

--
-- Name: dashboard_user_preferences dashboard_user_preferences_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_user_preferences
    ADD CONSTRAINT dashboard_user_preferences_pkey PRIMARY KEY (dashboard_user_preference_id);

--
-- Name: dashboard_versions dashboard_versions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_versions
    ADD CONSTRAINT dashboard_versions_pkey PRIMARY KEY (dashboard_version_id);

--
-- Name: dashboards dashboards_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboards
    ADD CONSTRAINT dashboards_pkey PRIMARY KEY (dashboard_id);

--
-- Name: data_source_binding_events data_source_binding_events_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_binding_events
    ADD CONSTRAINT data_source_binding_events_pkey PRIMARY KEY (data_binding_event_id);

--
-- Name: data_source_bindings data_source_bindings_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_bindings
    ADD CONSTRAINT data_source_bindings_pkey PRIMARY KEY (binding_id);

--
-- Name: data_source_credential_events data_source_credential_events_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_credential_events
    ADD CONSTRAINT data_source_credential_events_pkey PRIMARY KEY (source_credential_event_id);

--
-- Name: data_source_credential_references data_source_credential_references_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_credential_references
    ADD CONSTRAINT data_source_credential_references_pkey PRIMARY KEY (credentials_ref);

--
-- Name: data_source_definition_events data_source_definition_events_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_definition_events
    ADD CONSTRAINT data_source_definition_events_pkey PRIMARY KEY (data_source_event_id);

--
-- Name: data_source_definitions data_source_definitions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_definitions
    ADD CONSTRAINT data_source_definitions_pkey PRIMARY KEY (data_source_id);

--
-- Name: fleet_planning_policies fleet_planning_policies_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.fleet_planning_policies
    ADD CONSTRAINT fleet_planning_policies_pkey PRIMARY KEY (fleet_planning_policy_id);

--
-- Name: fleet_planning_policies fleet_planning_policies_scope_uniq; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.fleet_planning_policies
    ADD CONSTRAINT fleet_planning_policies_scope_uniq UNIQUE (organization_id, mission_id, fleet_planning_policy_id);

--
-- Name: fleet_planning_policy_approvals fleet_planning_policy_approvals_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.fleet_planning_policy_approvals
    ADD CONSTRAINT fleet_planning_policy_approvals_pkey PRIMARY KEY (fleet_planning_policy_approval_id);

--
-- Name: fleet_planning_policy_versions fleet_planning_policy_versions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.fleet_planning_policy_versions
    ADD CONSTRAINT fleet_planning_policy_versions_pkey PRIMARY KEY (fleet_planning_policy_version_id);

--
-- Name: fleet_planning_policy_versions fleet_planning_policy_versions_scope_uniq; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.fleet_planning_policy_versions
    ADD CONSTRAINT fleet_planning_policy_versions_scope_uniq UNIQUE (organization_id, mission_id, fleet_planning_policy_id, version);

--
-- Name: governed_binding_artifacts governed_binding_artifacts_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_binding_artifacts
    ADD CONSTRAINT governed_binding_artifacts_pkey PRIMARY KEY (organization_id, mission_id, artifact_sha256);

--
-- Name: governed_binding_rules governed_binding_rules_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_binding_rules
    ADD CONSTRAINT governed_binding_rules_pkey PRIMARY KEY (id);

--
-- Name: governed_binding_set_members governed_binding_set_members_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_binding_set_members
    ADD CONSTRAINT governed_binding_set_members_pkey PRIMARY KEY (id);

--
-- Name: governed_binding_sets governed_binding_sets_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_binding_sets
    ADD CONSTRAINT governed_binding_sets_pkey PRIMARY KEY (id);

--
-- Name: governed_capability_instances governed_capability_instances_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_capability_instances
    ADD CONSTRAINT governed_capability_instances_pkey PRIMARY KEY (id);

--
-- Name: governed_derived_telemetry_definitions governed_derived_telemetry_definitions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_derived_telemetry_definitions
    ADD CONSTRAINT governed_derived_telemetry_definitions_pkey PRIMARY KEY (id);

--
-- Name: governed_packet_definition_fields governed_packet_definition_fields_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_packet_definition_fields
    ADD CONSTRAINT governed_packet_definition_fields_pkey PRIMARY KEY (id);

--
-- Name: governed_packet_definitions governed_packet_definitions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_packet_definitions
    ADD CONSTRAINT governed_packet_definitions_pkey PRIMARY KEY (id);

--
-- Name: ground_station_availability_windows ground_station_availability_windows_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.ground_station_availability_windows
    ADD CONSTRAINT ground_station_availability_windows_pkey PRIMARY KEY (window_id);

--
-- Name: mission_config_change_sets mission_config_change_sets_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_change_sets
    ADD CONSTRAINT mission_config_change_sets_pkey PRIMARY KEY (change_set_id);

--
-- Name: mission_config_changes mission_config_changes_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_changes
    ADD CONSTRAINT mission_config_changes_pkey PRIMARY KEY (change_id);

--
-- Name: mission_config_heads mission_config_heads_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_heads
    ADD CONSTRAINT mission_config_heads_pkey PRIMARY KEY (mission_id);

--
-- Name: mission_config_ops mission_config_ops_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_ops
    ADD CONSTRAINT mission_config_ops_pkey PRIMARY KEY (op_id);

--
-- Name: mission_config_reviews mission_config_reviews_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_reviews
    ADD CONSTRAINT mission_config_reviews_pkey PRIMARY KEY (review_id);

--
-- Name: mission_config_revision_entries mission_config_revision_entries_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_revision_entries
    ADD CONSTRAINT mission_config_revision_entries_pkey PRIMARY KEY (entry_id);

--
-- Name: mission_config_revisions mission_config_revisions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_revisions
    ADD CONSTRAINT mission_config_revisions_pkey PRIMARY KEY (revision_id);

--
-- Name: mission_model_authored_versions mission_model_authored_versions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_authored_versions
    ADD CONSTRAINT mission_model_authored_versions_pkey PRIMARY KEY (organization_id, mission_id, version);

--
-- Name: mission_model_comparison_reports mission_model_comparison_reports_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_comparison_reports
    ADD CONSTRAINT mission_model_comparison_reports_pkey PRIMARY KEY (comparison_report_id);

--
-- Name: mission_model_composition_layers mission_model_composition_layers_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_composition_layers
    ADD CONSTRAINT mission_model_composition_layers_pkey PRIMARY KEY (organization_id, mission_id, composition_id, layer_id);

--
-- Name: mission_model_composition_numbers mission_model_composition_numbers_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_composition_numbers
    ADD CONSTRAINT mission_model_composition_numbers_pkey PRIMARY KEY (organization_id, mission_id, composition_id);

--
-- Name: mission_model_compositions mission_model_compositions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_compositions
    ADD CONSTRAINT mission_model_compositions_pkey PRIMARY KEY (organization_id, mission_id, composition_id);

--
-- Name: mission_model_decisions mission_model_decisions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_decisions
    ADD CONSTRAINT mission_model_decisions_pkey PRIMARY KEY (decision_id);

--
-- Name: mission_model_diagnostics mission_model_diagnostics_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_diagnostics
    ADD CONSTRAINT mission_model_diagnostics_pkey PRIMARY KEY (diagnostic_id);

--
-- Name: mission_model_layers mission_model_layers_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_layers
    ADD CONSTRAINT mission_model_layers_pkey PRIMARY KEY (layer_id);

--
-- Name: mission_model_qualification_cases mission_model_qualification_cases_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_qualification_cases
    ADD CONSTRAINT mission_model_qualification_cases_pkey PRIMARY KEY (qualification_case_id);

--
-- Name: mission_model_revision_layers mission_model_revision_layers_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_revision_layers
    ADD CONSTRAINT mission_model_revision_layers_pkey PRIMARY KEY (revision_id, layer_id);

--
-- Name: mission_model_revisions mission_model_revisions_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_revisions
    ADD CONSTRAINT mission_model_revisions_pkey PRIMARY KEY (revision_id);

--
-- Name: mission_model_runtime_plans mission_model_runtime_plans_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_runtime_plans
    ADD CONSTRAINT mission_model_runtime_plans_pkey PRIMARY KEY (revision_id, target);

--
-- Name: mission_source_endpoints mission_source_endpoints_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_source_endpoints
    ADD CONSTRAINT mission_source_endpoints_pkey PRIMARY KEY (source_endpoint_id);

--
-- Name: mission_spacecraft mission_spacecraft_org_scope_idx_uniq; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_spacecraft
    ADD CONSTRAINT mission_spacecraft_org_scope_idx_uniq UNIQUE (organization_id, mission_id, spacecraft_id);

--
-- Name: mission_spacecraft mission_spacecraft_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_spacecraft
    ADD CONSTRAINT mission_spacecraft_pkey PRIMARY KEY (spacecraft_id);

--
-- Name: mission_spacecraft mission_spacecraft_scope_idx_uniq; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_spacecraft
    ADD CONSTRAINT mission_spacecraft_scope_idx_uniq UNIQUE (mission_id, spacecraft_id);

--
-- Name: provider_accounts provider_accounts_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.provider_accounts
    ADD CONSTRAINT provider_accounts_pkey PRIMARY KEY (provider_account_id);

--
-- Name: provider_audit_entries provider_audit_entries_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.provider_audit_entries
    ADD CONSTRAINT provider_audit_entries_pkey PRIMARY KEY (provider_audit_entry_id);

--
-- Name: provider_credentials provider_credentials_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.provider_credentials
    ADD CONSTRAINT provider_credentials_pkey PRIMARY KEY (provider_credential_ref);

--
-- Name: provider_delivery_certificate_generations provider_delivery_certificate_generations_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.provider_delivery_certificate_generations
    ADD CONSTRAINT provider_delivery_certificate_generations_pkey PRIMARY KEY (fingerprint);

--
-- Name: provider_delivery_credentials provider_delivery_credentials_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.provider_delivery_credentials
    ADD CONSTRAINT provider_delivery_credentials_pkey PRIMARY KEY (credential_ref);

--
-- Name: spacecraft_config_overrides spacecraft_config_overrides_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_config_overrides
    ADD CONSTRAINT spacecraft_config_overrides_pkey PRIMARY KEY (mission_id, spacecraft_id, path);

--
-- Name: spacecraft_configuration_artifacts spacecraft_configuration_artifacts_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_configuration_artifacts
    ADD CONSTRAINT spacecraft_configuration_artifacts_pkey PRIMARY KEY (organization_id, mission_id, sha256);

--
-- Name: spacecraft_configuration_assignments spacecraft_configuration_assignments_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_configuration_assignments
    ADD CONSTRAINT spacecraft_configuration_assignments_pkey PRIMARY KEY (configuration_revision_id);

--
-- Name: spacecraft_configuration_heads spacecraft_configuration_heads_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_configuration_heads
    ADD CONSTRAINT spacecraft_configuration_heads_pkey PRIMARY KEY (organization_id, mission_id, spacecraft_id);

--
-- Name: spacecraft_configuration_review_members spacecraft_configuration_review_members_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_configuration_review_members
    ADD CONSTRAINT spacecraft_configuration_review_members_pkey PRIMARY KEY (mission_id, review_sha256, spacecraft_id);

--
-- Name: spacecraft_configuration_reviews spacecraft_configuration_reviews_pkey; Type: CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_configuration_reviews
    ADD CONSTRAINT spacecraft_configuration_reviews_pkey PRIMARY KEY (mission_id, review_sha256);

--
-- Name: activation_change_set_spacecraft_spacecraft_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX activation_change_set_spacecraft_spacecraft_idx ON management.activation_change_set_spacecraft USING btree (organization_id, mission_id, spacecraft_id);

--
-- Name: activation_decisions_request_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX activation_decisions_request_idx ON management.activation_decisions USING btree (activation_request_id, decided_at);

--
-- Name: activation_fleet_members_commanding_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX activation_fleet_members_commanding_idx ON management.activation_fleet_members USING btree (mission_id, fleet_sha256, commanding_enabled);

--
-- Name: activation_fleet_members_sources_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX activation_fleet_members_sources_idx ON management.activation_fleet_members USING gin (source_endpoint_ids);

--
-- Name: activation_requests_review_sha256_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX activation_requests_review_sha256_idx ON management.activation_requests USING btree (organization_id, mission_id, ((metadata #>> '{value,configuration_review,review,sha256}'::text[]))) WHERE ((metadata #>> '{value,configuration_review,review,sha256}'::text[]) IS NOT NULL);

--
-- Name: activation_requests_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX activation_requests_scope_idx ON management.activation_requests USING btree (organization_id, mission_id, requested_at);

--
-- Name: application_installation_events_installation_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX application_installation_events_installation_idx ON management.application_installation_events USING btree (application_installation_id, occurred_at);

--
-- Name: application_installations_host_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX application_installations_host_scope_idx ON management.application_installations USING btree (organization_id, mission_id, scope_kind, scope_id);

--
-- Name: application_installations_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX application_installations_scope_idx ON management.application_installations USING btree (organization_id, mission_id, scope_kind, scope_id, application_key);

--
-- Name: application_packet_binding_configurations_input_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX application_packet_binding_configurations_input_idx ON management.application_packet_binding_configurations USING btree (application_installation_id, input_id, input_version);

--
-- Name: application_packet_binding_configurations_mission_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX application_packet_binding_configurations_mission_idx ON management.application_packet_binding_configurations USING btree (organization_id, mission_id);

--
-- Name: application_packet_binding_resources_identity_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX application_packet_binding_resources_identity_idx ON management.application_packet_binding_resources USING btree (packet_binding_id, resource_id);

--
-- Name: application_packet_bindings_configuration_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX application_packet_bindings_configuration_idx ON management.application_packet_bindings USING btree (packet_binding_configuration_id);

--
-- Name: automation_grant_decisions_grant_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX automation_grant_decisions_grant_index ON management.automation_grant_decisions USING btree (organization_id, mission_id, automation_grant_id);

--
-- Name: automation_grant_operations_scope_index; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX automation_grant_operations_scope_index ON management.automation_grant_operations USING btree (organization_id, mission_id, operation_id);

--
-- Name: automation_grants_mission_state_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX automation_grants_mission_state_idx ON management.automation_grants USING btree (organization_id, mission_id, lifecycle_state, valid_until);

--
-- Name: automation_grants_one_active_per_service_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX automation_grants_one_active_per_service_idx ON management.automation_grants USING btree (organization_id, mission_id, service_identity_id) WHERE ((lifecycle_state)::text = ANY (ARRAY[('active'::character varying)::text, ('suspended'::character varying)::text]));

--
-- Name: automation_grants_replaces_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX automation_grants_replaces_index ON management.automation_grants USING btree (organization_id, mission_id, replaces_grant_id);

--
-- Name: automation_grants_state_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX automation_grants_state_index ON management.automation_grants USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: catalog_artifacts_mission_id_catalog_database_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_artifacts_mission_id_catalog_database_id_index ON management.catalog_artifacts USING btree (mission_id, catalog_database_id);

--
-- Name: catalog_artifacts_mission_id_catalog_family_uploaded_at_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_artifacts_mission_id_catalog_family_uploaded_at_index ON management.catalog_artifacts USING btree (mission_id, catalog_family, uploaded_at);

--
-- Name: catalog_artifacts_mission_id_content_sha256_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_artifacts_mission_id_content_sha256_index ON management.catalog_artifacts USING btree (mission_id, content_sha256);

--
-- Name: catalog_artifacts_organization_id_mission_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_artifacts_organization_id_mission_id_index ON management.catalog_artifacts USING btree (organization_id, mission_id);

--
-- Name: catalog_databases_mission_slug_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX catalog_databases_mission_slug_idx ON management.catalog_databases USING btree (organization_id, mission_id, slug);

--
-- Name: catalog_databases_organization_id_mission_id_catalog_family_ind; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_databases_organization_id_mission_id_catalog_family_ind ON management.catalog_databases USING btree (organization_id, mission_id, catalog_family);

--
-- Name: catalog_databases_organization_id_mission_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_databases_organization_id_mission_id_index ON management.catalog_databases USING btree (organization_id, mission_id);

--
-- Name: catalog_import_runs_mission_id_artifact_id_started_at_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_import_runs_mission_id_artifact_id_started_at_index ON management.catalog_import_runs USING btree (mission_id, artifact_id, started_at);

--
-- Name: catalog_import_runs_mission_id_catalog_database_id_started_at_i; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_import_runs_mission_id_catalog_database_id_started_at_i ON management.catalog_import_runs USING btree (mission_id, catalog_database_id, started_at);

--
-- Name: catalog_import_runs_mission_id_importer_key_started_at_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_import_runs_mission_id_importer_key_started_at_index ON management.catalog_import_runs USING btree (mission_id, importer_key, started_at);

--
-- Name: catalog_import_runs_mission_id_status_started_at_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_import_runs_mission_id_status_started_at_index ON management.catalog_import_runs USING btree (mission_id, status, started_at);

--
-- Name: catalog_import_runs_organization_id_mission_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_import_runs_organization_id_mission_id_index ON management.catalog_import_runs USING btree (organization_id, mission_id);

--
-- Name: catalog_revisions_artifact_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_revisions_artifact_id_index ON management.catalog_revisions USING btree (artifact_id);

--
-- Name: catalog_revisions_database_label_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX catalog_revisions_database_label_idx ON management.catalog_revisions USING btree (catalog_database_id, revision_label);

--
-- Name: catalog_revisions_database_number_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX catalog_revisions_database_number_idx ON management.catalog_revisions USING btree (catalog_database_id, revision_number);

--
-- Name: catalog_revisions_import_run_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX catalog_revisions_import_run_idx ON management.catalog_revisions USING btree (import_run_id);

--
-- Name: catalog_revisions_mission_model_revision_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_revisions_mission_model_revision_id_index ON management.catalog_revisions USING btree (mission_model_revision_id);

--
-- Name: catalog_revisions_organization_id_mission_id_catalog_database_i; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX catalog_revisions_organization_id_mission_id_catalog_database_i ON management.catalog_revisions USING btree (organization_id, mission_id, catalog_database_id);

--
-- Name: comms_routing_rule_events_rule_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX comms_routing_rule_events_rule_idx ON management.comms_routing_rule_events USING btree (organization_id, mission_id, routing_rule_id);

--
-- Name: comms_routing_rules_org_mission_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX comms_routing_rules_org_mission_idx ON management.comms_routing_rules USING btree (organization_id, mission_id);

--
-- Name: comms_routing_rules_profile_route_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX comms_routing_rules_profile_route_idx ON management.comms_routing_rules USING btree (mission_id, spacecraft_id, profile_rule_id, ground_station_id, leg_direction) WHERE ((origin)::text = 'profile'::text);

--
-- Name: comms_routing_rules_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX comms_routing_rules_scope_idx ON management.comms_routing_rules USING btree (mission_id, routing_rule_id);

--
-- Name: comms_routing_rules_spacecraft_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX comms_routing_rules_spacecraft_idx ON management.comms_routing_rules USING btree (organization_id, mission_id, spacecraft_id);

--
-- Name: comms_routing_rules_transport_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX comms_routing_rules_transport_idx ON management.comms_routing_rules USING btree (organization_id, mission_id, transport_id);

--
-- Name: comms_transports_mission_provider_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX comms_transports_mission_provider_idx ON management.comms_transports USING btree (mission_id, mission_provider_id, mission_provider_version);

--
-- Name: comms_transports_org_mission_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX comms_transports_org_mission_idx ON management.comms_transports USING btree (organization_id, mission_id);

--
-- Name: comms_transports_provider_profile_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX comms_transports_provider_profile_idx ON management.comms_transports USING btree (mission_id, materialized_provider_profile_id);

--
-- Name: comms_transports_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX comms_transports_scope_idx ON management.comms_transports USING btree (mission_id, transport_id, version);

--
-- Name: contact_link_assignments_organization_id_mission_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_link_assignments_organization_id_mission_id_index ON management.contact_link_assignments USING btree (organization_id, mission_id);

--
-- Name: contact_link_assignments_organization_id_mission_id_path_templa; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_link_assignments_organization_id_mission_id_path_templa ON management.contact_link_assignments USING btree (organization_id, mission_id, path_template_id);

--
-- Name: contact_link_assignments_organization_id_mission_id_source_endp; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_link_assignments_organization_id_mission_id_source_endp ON management.contact_link_assignments USING btree (organization_id, mission_id, source_endpoint_ref);

--
-- Name: contact_link_assignments_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_link_assignments_scope_idx ON management.contact_link_assignments USING btree (mission_id, link_assignment_id);

--
-- Name: contact_opportunity_snapshots_contact_planning_run_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_opportunity_snapshots_contact_planning_run_id_index ON management.contact_opportunity_snapshots USING btree (contact_planning_run_id);

--
-- Name: contact_opportunity_snapshots_content_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_opportunity_snapshots_content_idx ON management.contact_opportunity_snapshots USING btree (contact_planning_search_id, provider_opportunity_ref, content_sha256);

--
-- Name: contact_opportunity_snapshots_requirement_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_opportunity_snapshots_requirement_idx ON management.contact_opportunity_snapshots USING btree (organization_id, mission_id, contact_requirement_id, starts_at);

--
-- Name: contact_path_templates_organization_id_mission_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_path_templates_organization_id_mission_id_index ON management.contact_path_templates USING btree (organization_id, mission_id);

--
-- Name: contact_path_templates_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_path_templates_scope_idx ON management.contact_path_templates USING btree (mission_id, path_template_id, version);

--
-- Name: contact_plan_approvals_version_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_plan_approvals_version_idx ON management.contact_plan_approvals USING btree (contact_plan_id, contact_plan_version);

--
-- Name: contact_plan_opportunity_refs_identity_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_plan_opportunity_refs_identity_idx ON management.contact_plan_opportunity_refs USING btree (contact_plan_id, contact_plan_version, contact_opportunity_snapshot_id);

--
-- Name: contact_plan_requirement_refs_identity_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_plan_requirement_refs_identity_idx ON management.contact_plan_requirement_refs USING btree (contact_plan_id, contact_plan_version, contact_requirement_id);

--
-- Name: contact_plan_run_refs_identity_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_plan_run_refs_identity_idx ON management.contact_plan_run_refs USING btree (contact_plan_id, contact_plan_version, contact_planning_run_id);

--
-- Name: contact_planning_runs_requirement_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_planning_runs_requirement_idx ON management.contact_planning_runs USING btree (organization_id, mission_id, contact_requirement_id, started_at);

--
-- Name: contact_planning_searches_mission_outcome_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_planning_searches_mission_outcome_idx ON management.contact_planning_searches USING btree (organization_id, mission_id, outcome);

--
-- Name: contact_planning_searches_route_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_planning_searches_route_idx ON management.contact_planning_searches USING btree (contact_planning_run_id, route_key);

--
-- Name: contact_plans_mission_operation_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_plans_mission_operation_id_index ON management.contact_plans USING btree (mission_id, operation_id) WHERE (operation_id IS NOT NULL);

--
-- Name: contact_plans_mission_state_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_plans_mission_state_idx ON management.contact_plans USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: contact_provider_profiles_organization_id_mission_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_provider_profiles_organization_id_mission_id_index ON management.contact_provider_profiles USING btree (organization_id, mission_id);

--
-- Name: contact_provider_profiles_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_provider_profiles_scope_idx ON management.contact_provider_profiles USING btree (mission_id, provider_profile_id, version);

--
-- Name: contact_requirement_occurrences_horizon_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_requirement_occurrences_horizon_idx ON management.contact_requirement_occurrences USING btree (organization_id, mission_id, occurrence_at, generation_state);

--
-- Name: contact_requirement_occurrences_spacecraft_identity_uniq; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_requirement_occurrences_spacecraft_identity_uniq ON management.contact_requirement_occurrences USING btree (organization_id, mission_id, contact_requirement_template_id, contact_requirement_template_version, occurrence_at, spacecraft_id);

--
-- Name: contact_requirement_template_versions_spacecraft_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_requirement_template_versions_spacecraft_idx ON management.contact_requirement_template_versions USING btree (organization_id, mission_id, spacecraft_id) WHERE (spacecraft_id IS NOT NULL);

--
-- Name: contact_requirement_templates_mission_state_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_requirement_templates_mission_state_idx ON management.contact_requirement_templates USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: contact_requirement_versions_mission_horizon_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_requirement_versions_mission_horizon_idx ON management.contact_requirement_versions USING btree (organization_id, mission_id, earliest_start, latest_end) WHERE (earliest_start IS NOT NULL);

--
-- Name: contact_requirement_versions_requirement_version_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_requirement_versions_requirement_version_idx ON management.contact_requirement_versions USING btree (contact_requirement_id, version);

--
-- Name: contact_requirement_versions_spacecraft_horizon_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_requirement_versions_spacecraft_horizon_idx ON management.contact_requirement_versions USING btree (spacecraft_id, organization_id, mission_id, earliest_start, latest_end);

--
-- Name: contact_requirements_active_mission_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_requirements_active_mission_idx ON management.contact_requirements USING btree (organization_id, mission_id) WHERE ((lifecycle_state)::text = 'active'::text);

--
-- Name: contact_requirements_inactive_mission_state_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_requirements_inactive_mission_state_idx ON management.contact_requirements USING btree (organization_id, mission_id, lifecycle_state) WHERE ((lifecycle_state)::text <> 'active'::text);

--
-- Name: contact_transport_profiles_organization_id_mission_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX contact_transport_profiles_organization_id_mission_id_index ON management.contact_transport_profiles USING btree (organization_id, mission_id);

--
-- Name: contact_transport_profiles_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX contact_transport_profiles_scope_idx ON management.contact_transport_profiles USING btree (mission_id, transport_profile_id, version);

--
-- Name: dashboard_deployments_scope_dashboard_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX dashboard_deployments_scope_dashboard_idx ON management.dashboard_deployments USING btree (organization_id, mission_id, dashboard_id);

--
-- Name: dashboard_investigation_presets_dashboard_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX dashboard_investigation_presets_dashboard_idx ON management.dashboard_investigation_presets USING btree (organization_id, mission_id, dashboard_id, inserted_at);

--
-- Name: dashboard_investigation_presets_dashboard_name_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX dashboard_investigation_presets_dashboard_name_idx ON management.dashboard_investigation_presets USING btree (organization_id, mission_id, dashboard_id, name);

--
-- Name: dashboard_investigation_presets_kind_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX dashboard_investigation_presets_kind_idx ON management.dashboard_investigation_presets USING btree (organization_id, mission_id, preset_kind);

--
-- Name: dashboard_library_items_scope_name_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX dashboard_library_items_scope_name_idx ON management.dashboard_library_items USING btree (organization_id, mission_id, name);

--
-- Name: dashboard_library_versions_item_version_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX dashboard_library_versions_item_version_idx ON management.dashboard_library_versions USING btree (dashboard_library_item_id, version);

--
-- Name: dashboard_lifecycle_events_dashboard_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX dashboard_lifecycle_events_dashboard_idx ON management.dashboard_lifecycle_events USING btree (organization_id, mission_id, dashboard_id);

--
-- Name: dashboard_lifecycle_events_type_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX dashboard_lifecycle_events_type_idx ON management.dashboard_lifecycle_events USING btree (organization_id, mission_id, event_type);

--
-- Name: dashboard_playlists_scope_name_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX dashboard_playlists_scope_name_idx ON management.dashboard_playlists USING btree (organization_id, mission_id, name);

--
-- Name: dashboard_shares_organization_id_mission_id_dashboard_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX dashboard_shares_organization_id_mission_id_dashboard_id_index ON management.dashboard_shares USING btree (organization_id, mission_id, dashboard_id);

--
-- Name: dashboard_snapshots_scope_dashboard_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX dashboard_snapshots_scope_dashboard_idx ON management.dashboard_snapshots USING btree (organization_id, mission_id, dashboard_id);

--
-- Name: dashboard_user_preferences_navigation_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX dashboard_user_preferences_navigation_idx ON management.dashboard_user_preferences USING btree (organization_id, mission_id, user_id, starred, last_viewed_at);

--
-- Name: dashboard_user_preferences_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX dashboard_user_preferences_scope_idx ON management.dashboard_user_preferences USING btree (organization_id, mission_id, user_id, dashboard_id);

--
-- Name: dashboard_versions_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX dashboard_versions_scope_idx ON management.dashboard_versions USING btree (organization_id, mission_id, dashboard_id);

--
-- Name: dashboard_versions_scope_version_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX dashboard_versions_scope_version_idx ON management.dashboard_versions USING btree (organization_id, mission_id, dashboard_id, version);

--
-- Name: dashboards_org_mission_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX dashboards_org_mission_idx ON management.dashboards USING btree (organization_id, mission_id);

--
-- Name: dashboards_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX dashboards_scope_idx ON management.dashboards USING btree (mission_id, dashboard_id);

--
-- Name: data_source_binding_events_binding_time_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_binding_events_binding_time_idx ON management.data_source_binding_events USING btree (binding_id, occurred_at);

--
-- Name: data_source_binding_events_current_source_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_binding_events_current_source_idx ON management.data_source_binding_events USING btree (current_data_source_id);

--
-- Name: data_source_binding_events_scope_type_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_binding_events_scope_type_idx ON management.data_source_binding_events USING btree (organization_id, mission_id, event_type);

--
-- Name: data_source_bindings_data_source_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_bindings_data_source_idx ON management.data_source_bindings USING btree (data_source_id);

--
-- Name: data_source_bindings_resolution_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_bindings_resolution_idx ON management.data_source_bindings USING btree (organization_id, mission_id, realm, logical_source);

--
-- Name: data_source_bindings_status_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_bindings_status_scope_idx ON management.data_source_bindings USING btree (status, organization_id, mission_id);

--
-- Name: data_source_credential_events_ref_time_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_credential_events_ref_time_idx ON management.data_source_credential_events USING btree (credentials_ref, occurred_at);

--
-- Name: data_source_credential_events_scope_type_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_credential_events_scope_type_idx ON management.data_source_credential_events USING btree (organization_id, mission_id, event_type);

--
-- Name: data_source_credentials_data_source_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_credentials_data_source_idx ON management.data_source_credential_references USING btree (data_source_id);

--
-- Name: data_source_credentials_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_credentials_scope_idx ON management.data_source_credential_references USING btree (organization_id, mission_id);

--
-- Name: data_source_definition_events_scope_type_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_definition_events_scope_type_idx ON management.data_source_definition_events USING btree (organization_id, mission_id, event_type);

--
-- Name: data_source_definition_events_source_time_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_definition_events_source_time_idx ON management.data_source_definition_events USING btree (data_source_id, occurred_at);

--
-- Name: data_source_definitions_org_mission_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_definitions_org_mission_idx ON management.data_source_definitions USING btree (organization_id, mission_id);

--
-- Name: data_source_definitions_status_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX data_source_definitions_status_scope_idx ON management.data_source_definitions USING btree (status, organization_id, mission_id);

--
-- Name: fleet_planning_policies_mission_uniq; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX fleet_planning_policies_mission_uniq ON management.fleet_planning_policies USING btree (organization_id, mission_id);

--
-- Name: fleet_planning_policy_approvals_version_uniq; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX fleet_planning_policy_approvals_version_uniq ON management.fleet_planning_policy_approvals USING btree (organization_id, mission_id, fleet_planning_policy_id, fleet_planning_policy_version);

--
-- Name: governed_binding_rules_binding_set_row_id_priority_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX governed_binding_rules_binding_set_row_id_priority_index ON management.governed_binding_rules USING btree (binding_set_row_id, priority);

--
-- Name: governed_binding_rules_binding_set_rule_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX governed_binding_rules_binding_set_rule_idx ON management.governed_binding_rules USING btree (binding_set_row_id, binding_rule_id);

--
-- Name: governed_binding_rules_instance_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX governed_binding_rules_instance_idx ON management.governed_binding_rules USING btree (binding_set_row_id, capability_instance_id);

--
-- Name: governed_binding_rules_source_endpoint_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX governed_binding_rules_source_endpoint_idx ON management.governed_binding_rules USING btree (binding_set_row_id, source_endpoint_ref);

--
-- Name: governed_binding_set_members_endpoint_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX governed_binding_set_members_endpoint_idx ON management.governed_binding_set_members USING btree (binding_set_row_id, COALESCE(source_endpoint_ref, ''::character varying));

--
-- Name: governed_binding_sets_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX governed_binding_sets_scope_idx ON management.governed_binding_sets USING btree (mission_id, binding_set_id, version);

--
-- Name: governed_binding_sets_tenant_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX governed_binding_sets_tenant_idx ON management.governed_binding_sets USING btree (id, organization_id, mission_id);

--
-- Name: governed_capability_instances_binding_set_instance_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX governed_capability_instances_binding_set_instance_idx ON management.governed_capability_instances USING btree (binding_set_row_id, capability_instance_id);

--
-- Name: governed_capability_instances_binding_set_row_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX governed_capability_instances_binding_set_row_id_index ON management.governed_capability_instances USING btree (binding_set_row_id);

--
-- Name: governed_derived_telemetry_definitions_mission_id_point_id_inde; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX governed_derived_telemetry_definitions_mission_id_point_id_inde ON management.governed_derived_telemetry_definitions USING btree (mission_id, point_id);

--
-- Name: governed_derived_telemetry_definitions_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX governed_derived_telemetry_definitions_scope_idx ON management.governed_derived_telemetry_definitions USING btree (mission_id, derived_definition_id, version);

--
-- Name: governed_packet_definition_fields_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX governed_packet_definition_fields_scope_idx ON management.governed_packet_definition_fields USING btree (packet_definition_row_id, field_id);

--
-- Name: governed_packet_definitions_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX governed_packet_definitions_scope_idx ON management.governed_packet_definitions USING btree (mission_id, packet_definition_id, version);

--
-- Name: ground_station_availability_provider_ref_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX ground_station_availability_provider_ref_idx ON management.ground_station_availability_windows USING btree (mission_id, provider_ref) WHERE (provider_ref IS NOT NULL);

--
-- Name: ground_station_availability_windows_mission_id_ground_station_i; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX ground_station_availability_windows_mission_id_ground_station_i ON management.ground_station_availability_windows USING btree (mission_id, ground_station_id, starts_at);

--
-- Name: ground_stations_code_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX ground_stations_code_idx ON management.ground_stations USING btree (mission_id, code) WHERE ((code IS NOT NULL) AND ((lifecycle_state)::text = 'active'::text));

--
-- Name: ground_stations_org_mission_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX ground_stations_org_mission_idx ON management.ground_stations USING btree (organization_id, mission_id);

--
-- Name: ground_stations_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX ground_stations_scope_idx ON management.ground_stations USING btree (mission_id, ground_station_id);

--
-- Name: mission_config_change_sets_mission_id_state_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_config_change_sets_mission_id_state_index ON management.mission_config_change_sets USING btree (mission_id, state);

--
-- Name: mission_config_change_sets_one_active_configuration_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_config_change_sets_one_active_configuration_idx ON management.mission_config_change_sets USING btree (mission_id) WHERE (((lane)::text = 'configuration'::text) AND (state IN ('open', 'in_review')));

--
-- Name: mission_config_change_sets_one_open_monitoring_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_config_change_sets_one_open_monitoring_idx ON management.mission_config_change_sets USING btree (mission_id) WHERE (((lane)::text = 'monitoring'::text) AND ((state)::text = 'open'::text));

--
-- Name: mission_config_change_sets_tenant_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_config_change_sets_tenant_idx ON management.mission_config_change_sets USING btree (organization_id, mission_id, change_set_id);

--
-- Name: mission_config_changes_change_set_id_position_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_config_changes_change_set_id_position_index ON management.mission_config_changes USING btree (change_set_id, "position");

--
-- Name: mission_config_ops_change_id_position_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_config_ops_change_id_position_index ON management.mission_config_ops USING btree (change_id, "position");

--
-- Name: mission_config_ops_change_set_id_kind_entity_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_config_ops_change_set_id_kind_entity_id_index ON management.mission_config_ops USING btree (change_set_id, kind, entity_id);

--
-- Name: mission_config_reviews_change_set_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_config_reviews_change_set_id_index ON management.mission_config_reviews USING btree (change_set_id);

--
-- Name: mission_config_reviews_organization_id_decided_at_DESC_review_i; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX "mission_config_reviews_organization_id_decided_at_DESC_review_i" ON management.mission_config_reviews USING btree (organization_id, decided_at DESC, review_id DESC);

--
-- Name: mission_config_revision_entries_entity_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_config_revision_entries_entity_idx ON management.mission_config_revision_entries USING btree (mission_id, kind, entity_id, revision_number);

--
-- Name: mission_config_revision_entries_revision_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_config_revision_entries_revision_id_index ON management.mission_config_revision_entries USING btree (revision_id);

--
-- Name: mission_config_revisions_number_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_config_revisions_number_idx ON management.mission_config_revisions USING btree (mission_id, revision_number);

--
-- Name: mission_model_authored_versions_change_set_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_authored_versions_change_set_id_index ON management.mission_model_authored_versions USING btree (change_set_id);

--
-- Name: mission_model_authored_versions_organization_id_mission_id_laye; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_authored_versions_organization_id_mission_id_laye ON management.mission_model_authored_versions USING btree (organization_id, mission_id, layer_id);

--
-- Name: mission_model_comparison_reports_identity_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_comparison_reports_identity_idx ON management.mission_model_comparison_reports USING btree (organization_id, mission_id, candidate_revision_id, binding_set_id, binding_set_version, report_sha256);

--
-- Name: mission_model_comparison_reports_no_binding_identity_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_comparison_reports_no_binding_identity_idx ON management.mission_model_comparison_reports USING btree (organization_id, mission_id, candidate_revision_id, report_sha256) WHERE (binding_set_id IS NULL);

--
-- Name: mission_model_composition_numbers_number_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_composition_numbers_number_idx ON management.mission_model_composition_numbers USING btree (organization_id, mission_id, number);

--
-- Name: mission_model_decisions_organization_id_mission_id_revision_id_; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_model_decisions_organization_id_mission_id_revision_id_ ON management.mission_model_decisions USING btree (organization_id, mission_id, revision_id);

--
-- Name: mission_model_decisions_revision_id_decision_index; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_decisions_revision_id_decision_index ON management.mission_model_decisions USING btree (revision_id, decision);

--
-- Name: mission_model_diagnostics_organization_id_mission_id_code_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_model_diagnostics_organization_id_mission_id_code_index ON management.mission_model_diagnostics USING btree (organization_id, mission_id, code);

--
-- Name: mission_model_diagnostics_revision_id_severity_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_model_diagnostics_revision_id_severity_index ON management.mission_model_diagnostics USING btree (revision_id, severity);

--
-- Name: mission_model_effective_revisions_head_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_effective_revisions_head_idx ON management.mission_model_effective_revisions USING btree (organization_id, mission_id, composition_id, COALESCE(authored_head, ''::character varying), compiler_version);

--
-- Name: mission_model_effective_revisions_revision_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_effective_revisions_revision_idx ON management.mission_model_effective_revisions USING btree (revision_id);

--
-- Name: mission_model_layers_mission_id_content_sha256_index; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_layers_mission_id_content_sha256_index ON management.mission_model_layers USING btree (mission_id, content_sha256);

--
-- Name: mission_model_layers_organization_id_mission_id_inserted_at_ind; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_model_layers_organization_id_mission_id_inserted_at_ind ON management.mission_model_layers USING btree (organization_id, mission_id, inserted_at);

--
-- Name: mission_model_layers_tenant_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_layers_tenant_idx ON management.mission_model_layers USING btree (organization_id, mission_id, layer_id);

--
-- Name: mission_model_qualification_cases_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_model_qualification_cases_scope_idx ON management.mission_model_qualification_cases USING btree (organization_id, mission_id, status);

--
-- Name: mission_model_revision_layers_revision_id_position_index; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_revision_layers_revision_id_position_index ON management.mission_model_revision_layers USING btree (revision_id, "position");

--
-- Name: mission_model_revisions_mission_id_content_sha256_index; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_revisions_mission_id_content_sha256_index ON management.mission_model_revisions USING btree (mission_id, content_sha256);

--
-- Name: mission_model_revisions_organization_id_mission_id_inserted_at_; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_model_revisions_organization_id_mission_id_inserted_at_ ON management.mission_model_revisions USING btree (organization_id, mission_id, inserted_at);

--
-- Name: mission_model_revisions_tenant_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_model_revisions_tenant_idx ON management.mission_model_revisions USING btree (organization_id, mission_id, revision_id, compiler_version);

--
-- Name: mission_model_runtime_plans_organization_id_mission_id_target_i; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_model_runtime_plans_organization_id_mission_id_target_i ON management.mission_model_runtime_plans USING btree (organization_id, mission_id, target);

--
-- Name: mission_model_runtime_plans_plan_id_index; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_model_runtime_plans_plan_id_index ON management.mission_model_runtime_plans USING btree (plan_id);

--
-- Name: mission_providers_org_mission_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_providers_org_mission_idx ON management.mission_providers USING btree (organization_id, mission_id);

--
-- Name: mission_providers_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_providers_scope_idx ON management.mission_providers USING btree (mission_id, provider_id, version);

--
-- Name: mission_source_endpoints_reference_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_source_endpoints_reference_idx ON management.mission_source_endpoints USING btree (mission_id, COALESCE(spacecraft_id, ''::character varying), source_ref) WHERE (source_ref IS NOT NULL);

--
-- Name: mission_source_endpoints_source_ref_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_source_endpoints_source_ref_idx ON management.mission_source_endpoints USING btree (mission_id, source_ref);

--
-- Name: mission_source_endpoints_spacecraft_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_source_endpoints_spacecraft_idx ON management.mission_source_endpoints USING btree (mission_id, spacecraft_id);

--
-- Name: mission_spacecraft_active_mission_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_spacecraft_active_mission_idx ON management.mission_spacecraft USING btree (mission_id) WHERE ((lifecycle_state)::text = 'active'::text);

--
-- Name: mission_spacecraft_name_cursor_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_spacecraft_name_cursor_idx ON management.mission_spacecraft USING btree (organization_id, mission_id, display_name COLLATE "C", spacecraft_id);

--
-- Name: mission_spacecraft_org_mission_scid_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_spacecraft_org_mission_scid_idx ON management.mission_spacecraft USING btree (organization_id, mission_id, scid) WHERE (scid IS NOT NULL);

--
-- Name: mission_spacecraft_org_mission_type_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_spacecraft_org_mission_type_idx ON management.mission_spacecraft USING btree (organization_id, mission_id, spacecraft_type_id) WHERE (spacecraft_type_id IS NOT NULL);

--
-- Name: mission_spacecraft_types_org_mission_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX mission_spacecraft_types_org_mission_idx ON management.mission_spacecraft_types USING btree (organization_id, mission_id);

--
-- Name: mission_spacecraft_types_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX mission_spacecraft_types_scope_idx ON management.mission_spacecraft_types USING btree (mission_id, spacecraft_type_id, version);

--
-- Name: provider_account_grants_mission_state_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX provider_account_grants_mission_state_idx ON management.provider_account_grants USING btree (organization_id, mission_id, lifecycle_state);

--
-- Name: provider_account_grants_org_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX provider_account_grants_org_scope_idx ON management.provider_account_grants USING btree (organization_id, mission_id, provider_account_grant_id, version);

--
-- Name: provider_account_grants_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX provider_account_grants_scope_idx ON management.provider_account_grants USING btree (provider_account_grant_id, version);

--
-- Name: provider_account_versions_org_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX provider_account_versions_org_scope_idx ON management.provider_account_versions USING btree (organization_id, provider_account_id, version);

--
-- Name: provider_account_versions_scope_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX provider_account_versions_scope_idx ON management.provider_account_versions USING btree (provider_account_id, version);

--
-- Name: provider_accounts_org_id_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX provider_accounts_org_id_idx ON management.provider_accounts USING btree (organization_id, provider_account_id);

--
-- Name: provider_accounts_org_state_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX provider_accounts_org_state_idx ON management.provider_accounts USING btree (organization_id, lifecycle_state);

--
-- Name: provider_audit_entries_account_time_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX provider_audit_entries_account_time_idx ON management.provider_audit_entries USING btree (organization_id, provider_account_id, recorded_at);

--
-- Name: provider_audit_entries_correlation_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX provider_audit_entries_correlation_idx ON management.provider_audit_entries USING btree (organization_id, correlation_id, recorded_at);

--
-- Name: provider_audit_entries_mission_time_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX provider_audit_entries_mission_time_idx ON management.provider_audit_entries USING btree (organization_id, mission_id, recorded_at);

--
-- Name: provider_audit_entries_org_action_time_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX provider_audit_entries_org_action_time_idx ON management.provider_audit_entries USING btree (organization_id, action, recorded_at);

--
-- Name: provider_audit_entries_org_time_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX provider_audit_entries_org_time_idx ON management.provider_audit_entries USING btree (organization_id, recorded_at);

--
-- Name: provider_credentials_account_status_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX provider_credentials_account_status_idx ON management.provider_credentials USING btree (organization_id, provider_account_id, status);

--
-- Name: provider_delivery_certificate_active_generation_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX provider_delivery_certificate_active_generation_idx ON management.provider_delivery_certificate_generations USING btree (credential_ref, state) WHERE (state = ANY (ARRAY['current'::text, 'previous'::text]));

--
-- Name: provider_delivery_certificate_generation_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX provider_delivery_certificate_generation_idx ON management.provider_delivery_certificate_generations USING btree (credential_ref, generation);

--
-- Name: provider_delivery_certificate_public_key_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX provider_delivery_certificate_public_key_idx ON management.provider_delivery_certificate_generations USING btree (public_key_fingerprint);

--
-- Name: provider_delivery_credential_binding_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX provider_delivery_credential_binding_idx ON management.provider_delivery_credentials USING btree (organization_id, mission_id, provider_binding_id);

--
-- Name: spacecraft_configuration_assignments_head_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX spacecraft_configuration_assignments_head_idx ON management.spacecraft_configuration_assignments USING btree (organization_id, mission_id, spacecraft_id, configuration_revision_id);

--
-- Name: spacecraft_configuration_assignments_version_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE UNIQUE INDEX spacecraft_configuration_assignments_version_idx ON management.spacecraft_configuration_assignments USING btree (organization_id, mission_id, spacecraft_id, version);

--
-- Name: spacecraft_configuration_review_members_spacecraft_idx; Type: INDEX; Schema: management; Owner: -
--

CREATE INDEX spacecraft_configuration_review_members_spacecraft_idx ON management.spacecraft_configuration_review_members USING btree (organization_id, mission_id, spacecraft_id);

--
-- Name: activation_change_set_spacecraft activation_change_set_spacecraft_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER activation_change_set_spacecraft_append_only_rows BEFORE DELETE OR UPDATE ON management.activation_change_set_spacecraft FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: activation_change_set_spacecraft activation_change_set_spacecraft_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER activation_change_set_spacecraft_append_only_truncate BEFORE TRUNCATE ON management.activation_change_set_spacecraft FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: activation_decisions activation_decisions_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER activation_decisions_append_only_rows BEFORE DELETE OR UPDATE ON management.activation_decisions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: activation_decisions activation_decisions_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER activation_decisions_append_only_truncate BEFORE TRUNCATE ON management.activation_decisions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: automation_grant_decisions automation_grant_decisions_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER automation_grant_decisions_append_only_rows BEFORE DELETE OR UPDATE ON management.automation_grant_decisions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: automation_grant_decisions automation_grant_decisions_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER automation_grant_decisions_append_only_truncate BEFORE TRUNCATE ON management.automation_grant_decisions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: contact_plan_approvals contact_plan_approvals_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER contact_plan_approvals_append_only_rows BEFORE DELETE OR UPDATE ON management.contact_plan_approvals FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: contact_plan_approvals contact_plan_approvals_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER contact_plan_approvals_append_only_truncate BEFORE TRUNCATE ON management.contact_plan_approvals FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: provider_delivery_certificate_generations delivery_prevent_delete; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER delivery_prevent_delete BEFORE DELETE ON management.provider_delivery_certificate_generations FOR EACH ROW EXECUTE FUNCTION management.cadence_provider_delivery_terminal();

--
-- Name: provider_delivery_credentials delivery_prevent_delete; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER delivery_prevent_delete BEFORE DELETE ON management.provider_delivery_credentials FOR EACH ROW EXECUTE FUNCTION management.cadence_provider_delivery_terminal();

--
-- Name: provider_delivery_certificate_generations delivery_prevent_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER delivery_prevent_truncate BEFORE TRUNCATE ON management.provider_delivery_certificate_generations FOR EACH STATEMENT EXECUTE FUNCTION management.cadence_provider_delivery_terminal();

--
-- Name: provider_delivery_credentials delivery_prevent_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER delivery_prevent_truncate BEFORE TRUNCATE ON management.provider_delivery_credentials FOR EACH STATEMENT EXECUTE FUNCTION management.cadence_provider_delivery_terminal();

--
-- Name: provider_delivery_certificate_generations delivery_terminal_update; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER delivery_terminal_update BEFORE UPDATE ON management.provider_delivery_certificate_generations FOR EACH ROW WHEN ((old.state = 'revoked'::text)) EXECUTE FUNCTION management.cadence_provider_delivery_terminal();

--
-- Name: provider_delivery_credentials delivery_terminal_update; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER delivery_terminal_update BEFORE UPDATE ON management.provider_delivery_credentials FOR EACH ROW WHEN ((old.retired_at IS NOT NULL)) EXECUTE FUNCTION management.cadence_provider_delivery_terminal();

--
-- Name: fleet_planning_policy_approvals fleet_planning_policy_approvals_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER fleet_planning_policy_approvals_append_only_rows BEFORE DELETE OR UPDATE ON management.fleet_planning_policy_approvals FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: fleet_planning_policy_approvals fleet_planning_policy_approvals_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER fleet_planning_policy_approvals_append_only_truncate BEFORE TRUNCATE ON management.fleet_planning_policy_approvals FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: governed_binding_artifacts governed_binding_artifacts_insert_only; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER governed_binding_artifacts_insert_only BEFORE UPDATE ON management.governed_binding_artifacts FOR EACH ROW EXECUTE FUNCTION management.governed_binding_insert_only();

--
-- Name: governed_binding_set_members governed_binding_set_members_insert_only; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER governed_binding_set_members_insert_only BEFORE DELETE OR UPDATE ON management.governed_binding_set_members FOR EACH ROW EXECUTE FUNCTION management.governed_binding_insert_only();

--
-- Name: governed_binding_sets governed_binding_sets_storage_immutable; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER governed_binding_sets_storage_immutable BEFORE UPDATE ON management.governed_binding_sets FOR EACH ROW EXECUTE FUNCTION management.governed_binding_set_storage_immutable();

--
-- Name: governed_packet_definition_fields governed_packet_definition_fields_fill_only; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER governed_packet_definition_fields_fill_only BEFORE UPDATE ON management.governed_packet_definition_fields FOR EACH ROW EXECUTE FUNCTION management.governed_packet_definition_field_fill_only();

--
-- Name: governed_packet_definition_fields governed_packet_definition_fields_no_delete; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER governed_packet_definition_fields_no_delete BEFORE DELETE ON management.governed_packet_definition_fields FOR EACH ROW EXECUTE FUNCTION management.governed_packet_definition_immutable();

--
-- Name: governed_packet_definition_fields governed_packet_definition_fields_no_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER governed_packet_definition_fields_no_truncate BEFORE TRUNCATE ON management.governed_packet_definition_fields FOR EACH STATEMENT EXECUTE FUNCTION management.governed_packet_definition_no_truncate();

--
-- Name: governed_packet_definitions governed_packet_definitions_immutable; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER governed_packet_definitions_immutable BEFORE DELETE OR UPDATE ON management.governed_packet_definitions FOR EACH ROW EXECUTE FUNCTION management.governed_packet_definition_immutable();

--
-- Name: governed_packet_definitions governed_packet_definitions_no_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER governed_packet_definitions_no_truncate BEFORE TRUNCATE ON management.governed_packet_definitions FOR EACH STATEMENT EXECUTE FUNCTION management.governed_packet_definition_no_truncate();

--
-- Name: mission_config_reviews mission_config_reviews_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_config_reviews_append_only_rows BEFORE DELETE OR UPDATE ON management.mission_config_reviews FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_config_reviews mission_config_reviews_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_config_reviews_append_only_truncate BEFORE TRUNCATE ON management.mission_config_reviews FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_config_revisions mission_config_revisions_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_config_revisions_append_only_rows BEFORE DELETE OR UPDATE ON management.mission_config_revisions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_config_revisions mission_config_revisions_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_config_revisions_append_only_truncate BEFORE TRUNCATE ON management.mission_config_revisions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_model_authored_versions mission_model_authored_versions_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_authored_versions_append_only_rows BEFORE DELETE OR UPDATE ON management.mission_model_authored_versions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_model_authored_versions mission_model_authored_versions_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_authored_versions_append_only_truncate BEFORE TRUNCATE ON management.mission_model_authored_versions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_model_authored_versions mission_model_authored_versions_applied; Type: TRIGGER; Schema: management; Owner: -
--

CREATE CONSTRAINT TRIGGER mission_model_authored_versions_applied AFTER INSERT ON management.mission_model_authored_versions DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION management.cadence_authored_version_applied();

--
-- Name: mission_model_composition_layers mission_model_composition_layers_immutable; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_composition_layers_immutable BEFORE DELETE OR UPDATE ON management.mission_model_composition_layers FOR EACH ROW EXECUTE FUNCTION management.mission_model_composition_immutable();

--
-- Name: mission_model_composition_layers mission_model_composition_layers_no_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_composition_layers_no_truncate BEFORE TRUNCATE ON management.mission_model_composition_layers FOR EACH STATEMENT EXECUTE FUNCTION management.mission_model_composition_immutable();

--
-- Name: mission_model_composition_numbers mission_model_composition_numbers_immutable; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_composition_numbers_immutable BEFORE DELETE OR UPDATE ON management.mission_model_composition_numbers FOR EACH ROW EXECUTE FUNCTION management.mission_model_composition_immutable();

--
-- Name: mission_model_composition_numbers mission_model_composition_numbers_no_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_composition_numbers_no_truncate BEFORE TRUNCATE ON management.mission_model_composition_numbers FOR EACH STATEMENT EXECUTE FUNCTION management.mission_model_composition_immutable();

--
-- Name: mission_model_compositions mission_model_compositions_immutable; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_compositions_immutable BEFORE DELETE OR UPDATE ON management.mission_model_compositions FOR EACH ROW EXECUTE FUNCTION management.mission_model_composition_immutable();

--
-- Name: mission_model_compositions mission_model_compositions_no_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_compositions_no_truncate BEFORE TRUNCATE ON management.mission_model_compositions FOR EACH STATEMENT EXECUTE FUNCTION management.mission_model_composition_immutable();

--
-- Name: mission_model_decisions mission_model_decisions_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_decisions_append_only_rows BEFORE DELETE OR UPDATE ON management.mission_model_decisions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_model_decisions mission_model_decisions_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_decisions_append_only_truncate BEFORE TRUNCATE ON management.mission_model_decisions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_model_effective_revisions mission_model_effective_revisions_immutable; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_effective_revisions_immutable BEFORE DELETE OR UPDATE ON management.mission_model_effective_revisions FOR EACH ROW EXECUTE FUNCTION management.mission_model_composition_immutable();

--
-- Name: mission_model_effective_revisions mission_model_effective_revisions_no_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_effective_revisions_no_truncate BEFORE TRUNCATE ON management.mission_model_effective_revisions FOR EACH STATEMENT EXECUTE FUNCTION management.mission_model_composition_immutable();

--
-- Name: mission_model_revisions mission_model_revisions_withdrawn_terminal; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER mission_model_revisions_withdrawn_terminal BEFORE UPDATE OF status ON management.mission_model_revisions FOR EACH ROW EXECUTE FUNCTION management.cadence_model_revision_withdrawn_terminal();

--
-- Name: spacecraft_configuration_artifacts spacecraft_configuration_artifacts_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER spacecraft_configuration_artifacts_append_only_rows BEFORE DELETE OR UPDATE ON management.spacecraft_configuration_artifacts FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_artifacts spacecraft_configuration_artifacts_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER spacecraft_configuration_artifacts_append_only_truncate BEFORE TRUNCATE ON management.spacecraft_configuration_artifacts FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_assignments spacecraft_configuration_assignments_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER spacecraft_configuration_assignments_append_only_rows BEFORE DELETE OR UPDATE ON management.spacecraft_configuration_assignments FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_assignments spacecraft_configuration_assignments_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER spacecraft_configuration_assignments_append_only_truncate BEFORE TRUNCATE ON management.spacecraft_configuration_assignments FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_review_members spacecraft_configuration_review_members_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER spacecraft_configuration_review_members_append_only_rows BEFORE DELETE OR UPDATE ON management.spacecraft_configuration_review_members FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_review_members spacecraft_configuration_review_members_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER spacecraft_configuration_review_members_append_only_truncate BEFORE TRUNCATE ON management.spacecraft_configuration_review_members FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_reviews spacecraft_configuration_reviews_append_only_rows; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER spacecraft_configuration_reviews_append_only_rows BEFORE DELETE OR UPDATE ON management.spacecraft_configuration_reviews FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: spacecraft_configuration_reviews spacecraft_configuration_reviews_append_only_truncate; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER spacecraft_configuration_reviews_append_only_truncate BEFORE TRUNCATE ON management.spacecraft_configuration_reviews FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: activation_change_set_spacecraft sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.activation_change_set_spacecraft FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: activation_fleet_entries sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.activation_fleet_entries FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: activation_fleet_members sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.activation_fleet_members FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: activation_fleets sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.activation_fleets FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: comms_routing_rule_events sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.comms_routing_rule_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: comms_routing_rules sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.comms_routing_rules FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: comms_transports sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.comms_transports FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_deployments sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.dashboard_deployments FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_investigation_presets sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.dashboard_investigation_presets FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_library_items sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.dashboard_library_items FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_lifecycle_events sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.dashboard_lifecycle_events FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_playlists sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.dashboard_playlists FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_shares sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.dashboard_shares FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_snapshots sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.dashboard_snapshots FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboard_user_preferences sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.dashboard_user_preferences FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: dashboards sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.dashboards FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: governed_binding_sets sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.governed_binding_sets FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: governed_derived_telemetry_definitions sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.governed_derived_telemetry_definitions FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: governed_packet_definitions sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.governed_packet_definitions FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: ground_station_availability_windows sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.ground_station_availability_windows FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: ground_stations sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.ground_stations FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_providers sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.mission_providers FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_source_endpoints sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.mission_source_endpoints FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_spacecraft sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.mission_spacecraft FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: mission_spacecraft_types sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.mission_spacecraft_types FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: provider_account_grants sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.provider_account_grants FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: provider_audit_entries sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.provider_audit_entries FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: spacecraft_config_overrides sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.spacecraft_config_overrides FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: spacecraft_configuration_review_members sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.spacecraft_configuration_review_members FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: spacecraft_configuration_reviews sync_organization_id_from_mission; Type: TRIGGER; Schema: management; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON management.spacecraft_configuration_reviews FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: activation_change_set_spacecraft activation_change_set_spacecraft_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_change_set_spacecraft
    ADD CONSTRAINT activation_change_set_spacecraft_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: activation_decisions activation_decisions_activation_request_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_decisions
    ADD CONSTRAINT activation_decisions_activation_request_id_fkey FOREIGN KEY (activation_request_id) REFERENCES management.activation_requests(activation_request_id) ON DELETE RESTRICT;

--
-- Name: activation_fleet_entries activation_fleet_entries_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_fleet_entries
    ADD CONSTRAINT activation_fleet_entries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: activation_fleet_members activation_fleet_members_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_fleet_members
    ADD CONSTRAINT activation_fleet_members_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: activation_fleets activation_fleets_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_fleets
    ADD CONSTRAINT activation_fleets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: activation_requests activation_requests_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.activation_requests
    ADD CONSTRAINT activation_requests_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: application_installation_events application_installation_events_installation_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_installation_events
    ADD CONSTRAINT application_installation_events_installation_fk FOREIGN KEY (application_installation_id) REFERENCES management.application_installations(application_installation_id) ON DELETE CASCADE;

--
-- Name: application_installations application_installations_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_installations
    ADD CONSTRAINT application_installations_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id) ON DELETE CASCADE;

--
-- Name: application_installations application_installations_spacecraft_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_installations
    ADD CONSTRAINT application_installations_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES management.mission_spacecraft(organization_id, mission_id, spacecraft_id) ON DELETE CASCADE;

--
-- Name: application_packet_binding_configurations application_packet_binding_configurations_installation_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_packet_binding_configurations
    ADD CONSTRAINT application_packet_binding_configurations_installation_fk FOREIGN KEY (application_installation_id) REFERENCES management.application_installations(application_installation_id) ON DELETE CASCADE;

--
-- Name: application_packet_binding_configurations application_packet_binding_configurations_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_packet_binding_configurations
    ADD CONSTRAINT application_packet_binding_configurations_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id) ON DELETE CASCADE;

--
-- Name: application_packet_binding_configurations application_packet_binding_configurations_spacecraft_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_packet_binding_configurations
    ADD CONSTRAINT application_packet_binding_configurations_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES management.mission_spacecraft(organization_id, mission_id, spacecraft_id) ON DELETE CASCADE;

--
-- Name: application_packet_binding_resources application_packet_binding_resources_binding_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_packet_binding_resources
    ADD CONSTRAINT application_packet_binding_resources_binding_fk FOREIGN KEY (packet_binding_id) REFERENCES management.application_packet_bindings(packet_binding_id) ON DELETE CASCADE;

--
-- Name: application_packet_bindings application_packet_bindings_configuration_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.application_packet_bindings
    ADD CONSTRAINT application_packet_bindings_configuration_fk FOREIGN KEY (packet_binding_configuration_id) REFERENCES management.application_packet_binding_configurations(packet_binding_configuration_id) ON DELETE CASCADE;

--
-- Name: automation_grants automation_grants_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.automation_grants
    ADD CONSTRAINT automation_grants_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: automation_grants automation_grants_policy_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.automation_grants
    ADD CONSTRAINT automation_grants_policy_version_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id, fleet_planning_policy_version) REFERENCES management.fleet_planning_policy_versions(organization_id, mission_id, fleet_planning_policy_id, version);

--
-- Name: automation_grants automation_grants_service_identity_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.automation_grants
    ADD CONSTRAINT automation_grants_service_identity_fk FOREIGN KEY (service_identity_id) REFERENCES platform.service_identities(service_identity_id);

--
-- Name: catalog_artifacts catalog_artifacts_catalog_database_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_artifacts
    ADD CONSTRAINT catalog_artifacts_catalog_database_id_fkey FOREIGN KEY (catalog_database_id) REFERENCES management.catalog_databases(catalog_database_id);

--
-- Name: catalog_artifacts catalog_artifacts_mission_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_artifacts
    ADD CONSTRAINT catalog_artifacts_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: catalog_databases catalog_databases_mission_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_databases
    ADD CONSTRAINT catalog_databases_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: catalog_import_runs catalog_import_runs_artifact_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_import_runs
    ADD CONSTRAINT catalog_import_runs_artifact_id_fkey FOREIGN KEY (artifact_id) REFERENCES management.catalog_artifacts(artifact_id);

--
-- Name: catalog_import_runs catalog_import_runs_catalog_database_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_import_runs
    ADD CONSTRAINT catalog_import_runs_catalog_database_id_fkey FOREIGN KEY (catalog_database_id) REFERENCES management.catalog_databases(catalog_database_id);

--
-- Name: catalog_import_runs catalog_import_runs_mission_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_import_runs
    ADD CONSTRAINT catalog_import_runs_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: catalog_revisions catalog_revisions_artifact_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_revisions
    ADD CONSTRAINT catalog_revisions_artifact_id_fkey FOREIGN KEY (artifact_id) REFERENCES management.catalog_artifacts(artifact_id);

--
-- Name: catalog_revisions catalog_revisions_catalog_database_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_revisions
    ADD CONSTRAINT catalog_revisions_catalog_database_id_fkey FOREIGN KEY (catalog_database_id) REFERENCES management.catalog_databases(catalog_database_id);

--
-- Name: catalog_revisions catalog_revisions_import_run_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_revisions
    ADD CONSTRAINT catalog_revisions_import_run_id_fkey FOREIGN KEY (import_run_id) REFERENCES management.catalog_import_runs(import_run_id);

--
-- Name: catalog_revisions catalog_revisions_mission_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_revisions
    ADD CONSTRAINT catalog_revisions_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: catalog_revisions catalog_revisions_mission_model_layer_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_revisions
    ADD CONSTRAINT catalog_revisions_mission_model_layer_id_fkey FOREIGN KEY (mission_model_layer_id) REFERENCES management.mission_model_layers(layer_id);

--
-- Name: catalog_revisions catalog_revisions_mission_model_revision_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.catalog_revisions
    ADD CONSTRAINT catalog_revisions_mission_model_revision_id_fkey FOREIGN KEY (mission_model_revision_id) REFERENCES management.mission_model_revisions(revision_id);

--
-- Name: comms_routing_rule_events comms_routing_rule_events_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.comms_routing_rule_events
    ADD CONSTRAINT comms_routing_rule_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: comms_routing_rules comms_routing_rules_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.comms_routing_rules
    ADD CONSTRAINT comms_routing_rules_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: comms_transports comms_transports_mission_provider_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.comms_transports
    ADD CONSTRAINT comms_transports_mission_provider_fk FOREIGN KEY (mission_id, mission_provider_id, mission_provider_version) REFERENCES management.mission_providers(mission_id, provider_id, version);

--
-- Name: comms_transports comms_transports_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.comms_transports
    ADD CONSTRAINT comms_transports_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: contact_opportunity_snapshots contact_opportunity_snapshots_requirement_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_opportunity_snapshots
    ADD CONSTRAINT contact_opportunity_snapshots_requirement_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, contact_requirement_version) REFERENCES management.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

--
-- Name: contact_opportunity_snapshots contact_opportunity_snapshots_run_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_opportunity_snapshots
    ADD CONSTRAINT contact_opportunity_snapshots_run_fk FOREIGN KEY (contact_planning_run_id) REFERENCES management.contact_planning_runs(contact_planning_run_id);

--
-- Name: contact_opportunity_snapshots contact_opportunity_snapshots_search_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_opportunity_snapshots
    ADD CONSTRAINT contact_opportunity_snapshots_search_fk FOREIGN KEY (contact_planning_search_id) REFERENCES management.contact_planning_searches(contact_planning_search_id);

--
-- Name: contact_plan_approvals contact_plan_approvals_automation_grant_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_approvals
    ADD CONSTRAINT contact_plan_approvals_automation_grant_fk FOREIGN KEY (automation_grant_id) REFERENCES management.automation_grants(automation_grant_id);

--
-- Name: contact_plan_approvals contact_plan_approvals_plan_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_approvals
    ADD CONSTRAINT contact_plan_approvals_plan_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES management.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_plan_opportunity_refs contact_plan_opportunity_refs_plan_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_opportunity_refs
    ADD CONSTRAINT contact_plan_opportunity_refs_plan_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES management.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_plan_opportunity_refs contact_plan_opportunity_refs_snapshot_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_opportunity_refs
    ADD CONSTRAINT contact_plan_opportunity_refs_snapshot_fk FOREIGN KEY (contact_opportunity_snapshot_id) REFERENCES management.contact_opportunity_snapshots(contact_opportunity_snapshot_id);

--
-- Name: contact_plan_requirement_refs contact_plan_requirement_refs_plan_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_requirement_refs
    ADD CONSTRAINT contact_plan_requirement_refs_plan_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES management.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_plan_requirement_refs contact_plan_requirement_refs_requirement_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_requirement_refs
    ADD CONSTRAINT contact_plan_requirement_refs_requirement_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, contact_requirement_version) REFERENCES management.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

--
-- Name: contact_plan_run_refs contact_plan_run_refs_plan_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_run_refs
    ADD CONSTRAINT contact_plan_run_refs_plan_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, contact_plan_version) REFERENCES management.contact_plan_versions(organization_id, mission_id, contact_plan_id, version);

--
-- Name: contact_plan_run_refs contact_plan_run_refs_run_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_run_refs
    ADD CONSTRAINT contact_plan_run_refs_run_fk FOREIGN KEY (contact_planning_run_id) REFERENCES management.contact_planning_runs(contact_planning_run_id);

--
-- Name: contact_plan_versions contact_plan_versions_plan_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plan_versions
    ADD CONSTRAINT contact_plan_versions_plan_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id) REFERENCES management.contact_plans(organization_id, mission_id, contact_plan_id);

--
-- Name: contact_planning_runs contact_planning_runs_requirement_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_planning_runs
    ADD CONSTRAINT contact_planning_runs_requirement_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, contact_requirement_version) REFERENCES management.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

--
-- Name: contact_planning_searches contact_planning_searches_run_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_planning_searches
    ADD CONSTRAINT contact_planning_searches_run_fk FOREIGN KEY (contact_planning_run_id) REFERENCES management.contact_planning_runs(contact_planning_run_id);

--
-- Name: contact_plans contact_plans_approved_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plans
    ADD CONSTRAINT contact_plans_approved_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, approved_version) REFERENCES management.contact_plan_versions(organization_id, mission_id, contact_plan_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: contact_plans contact_plans_current_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plans
    ADD CONSTRAINT contact_plans_current_version_fk FOREIGN KEY (organization_id, mission_id, contact_plan_id, current_version) REFERENCES management.contact_plan_versions(organization_id, mission_id, contact_plan_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: contact_plans contact_plans_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_plans
    ADD CONSTRAINT contact_plans_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: contact_requirement_occurrences contact_requirement_occurrences_requirement_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_occurrences
    ADD CONSTRAINT contact_requirement_occurrences_requirement_version_fk FOREIGN KEY (organization_id, mission_id, generated_contact_requirement_id, generated_contact_requirement_version) REFERENCES management.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version);

--
-- Name: contact_requirement_occurrences contact_requirement_occurrences_spacecraft_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_occurrences
    ADD CONSTRAINT contact_requirement_occurrences_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES management.mission_spacecraft(organization_id, mission_id, spacecraft_id);

--
-- Name: contact_requirement_occurrences contact_requirement_occurrences_template_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_occurrences
    ADD CONSTRAINT contact_requirement_occurrences_template_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_template_id, contact_requirement_template_version) REFERENCES management.contact_requirement_template_versions(organization_id, mission_id, contact_requirement_template_id, version);

--
-- Name: contact_requirement_template_versions contact_requirement_template_versions_spacecraft_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_template_versions
    ADD CONSTRAINT contact_requirement_template_versions_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES management.mission_spacecraft(organization_id, mission_id, spacecraft_id);

--
-- Name: contact_requirement_template_versions contact_requirement_template_versions_template_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_template_versions
    ADD CONSTRAINT contact_requirement_template_versions_template_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_template_id) REFERENCES management.contact_requirement_templates(organization_id, mission_id, contact_requirement_template_id);

--
-- Name: contact_requirement_templates contact_requirement_templates_current_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_templates
    ADD CONSTRAINT contact_requirement_templates_current_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_template_id, current_version) REFERENCES management.contact_requirement_template_versions(organization_id, mission_id, contact_requirement_template_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: contact_requirement_templates contact_requirement_templates_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_templates
    ADD CONSTRAINT contact_requirement_templates_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: contact_requirement_versions contact_requirement_versions_requirement_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_versions
    ADD CONSTRAINT contact_requirement_versions_requirement_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id) REFERENCES management.contact_requirements(organization_id, mission_id, contact_requirement_id);

--
-- Name: contact_requirement_versions contact_requirement_versions_spacecraft_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirement_versions
    ADD CONSTRAINT contact_requirement_versions_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES management.mission_spacecraft(organization_id, mission_id, spacecraft_id);

--
-- Name: contact_requirements contact_requirements_current_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirements
    ADD CONSTRAINT contact_requirements_current_version_fk FOREIGN KEY (organization_id, mission_id, contact_requirement_id, current_version) REFERENCES management.contact_requirement_versions(organization_id, mission_id, contact_requirement_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: contact_requirements contact_requirements_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.contact_requirements
    ADD CONSTRAINT contact_requirements_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_deployments dashboard_deployments_dashboard_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_deployments
    ADD CONSTRAINT dashboard_deployments_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES management.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_deployments dashboard_deployments_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_deployments
    ADD CONSTRAINT dashboard_deployments_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_investigation_presets dashboard_investigation_presets_dashboard_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_investigation_presets
    ADD CONSTRAINT dashboard_investigation_presets_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES management.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_investigation_presets dashboard_investigation_presets_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_investigation_presets
    ADD CONSTRAINT dashboard_investigation_presets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_library_items dashboard_library_items_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_library_items
    ADD CONSTRAINT dashboard_library_items_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_library_versions dashboard_library_versions_item_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_library_versions
    ADD CONSTRAINT dashboard_library_versions_item_fk FOREIGN KEY (dashboard_library_item_id) REFERENCES management.dashboard_library_items(dashboard_library_item_id) ON DELETE CASCADE;

--
-- Name: dashboard_lifecycle_events dashboard_lifecycle_events_dashboard_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_lifecycle_events
    ADD CONSTRAINT dashboard_lifecycle_events_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES management.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_lifecycle_events dashboard_lifecycle_events_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_lifecycle_events
    ADD CONSTRAINT dashboard_lifecycle_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_playlists dashboard_playlists_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_playlists
    ADD CONSTRAINT dashboard_playlists_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_shares dashboard_shares_dashboard_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_shares
    ADD CONSTRAINT dashboard_shares_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES management.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_shares dashboard_shares_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_shares
    ADD CONSTRAINT dashboard_shares_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_snapshots dashboard_snapshots_dashboard_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_snapshots
    ADD CONSTRAINT dashboard_snapshots_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES management.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_snapshots dashboard_snapshots_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_snapshots
    ADD CONSTRAINT dashboard_snapshots_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_user_preferences dashboard_user_preferences_dashboard_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_user_preferences
    ADD CONSTRAINT dashboard_user_preferences_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES management.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboard_user_preferences dashboard_user_preferences_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_user_preferences
    ADD CONSTRAINT dashboard_user_preferences_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: dashboard_user_preferences dashboard_user_preferences_user_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_user_preferences
    ADD CONSTRAINT dashboard_user_preferences_user_fk FOREIGN KEY (user_id) REFERENCES platform.users(user_id) ON DELETE CASCADE;

--
-- Name: dashboard_versions dashboard_versions_dashboard_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboard_versions
    ADD CONSTRAINT dashboard_versions_dashboard_fk FOREIGN KEY (dashboard_id) REFERENCES management.dashboards(dashboard_id) ON DELETE CASCADE;

--
-- Name: dashboards dashboards_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.dashboards
    ADD CONSTRAINT dashboards_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: data_source_binding_events data_source_binding_events_binding_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_binding_events
    ADD CONSTRAINT data_source_binding_events_binding_fk FOREIGN KEY (binding_id) REFERENCES management.data_source_bindings(binding_id);

--
-- Name: data_source_binding_events data_source_binding_events_org_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_binding_events
    ADD CONSTRAINT data_source_binding_events_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_binding_events data_source_binding_events_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_binding_events
    ADD CONSTRAINT data_source_binding_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: data_source_bindings data_source_bindings_data_source_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_bindings
    ADD CONSTRAINT data_source_bindings_data_source_fk FOREIGN KEY (data_source_id) REFERENCES management.data_source_definitions(data_source_id);

--
-- Name: data_source_bindings data_source_bindings_org_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_bindings
    ADD CONSTRAINT data_source_bindings_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_bindings data_source_bindings_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_bindings
    ADD CONSTRAINT data_source_bindings_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: data_source_credential_events data_source_credential_events_org_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_credential_events
    ADD CONSTRAINT data_source_credential_events_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_credential_events data_source_credential_events_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_credential_events
    ADD CONSTRAINT data_source_credential_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: data_source_credential_events data_source_credential_events_ref_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_credential_events
    ADD CONSTRAINT data_source_credential_events_ref_fk FOREIGN KEY (credentials_ref) REFERENCES management.data_source_credential_references(credentials_ref);

--
-- Name: data_source_credential_references data_source_credentials_org_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_credential_references
    ADD CONSTRAINT data_source_credentials_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_credential_references data_source_credentials_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_credential_references
    ADD CONSTRAINT data_source_credentials_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: data_source_definition_events data_source_definition_events_org_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_definition_events
    ADD CONSTRAINT data_source_definition_events_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_definition_events data_source_definition_events_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_definition_events
    ADD CONSTRAINT data_source_definition_events_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: data_source_definition_events data_source_definition_events_source_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_definition_events
    ADD CONSTRAINT data_source_definition_events_source_fk FOREIGN KEY (data_source_id) REFERENCES management.data_source_definitions(data_source_id);

--
-- Name: data_source_definitions data_source_definitions_credentials_ref_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_definitions
    ADD CONSTRAINT data_source_definitions_credentials_ref_fk FOREIGN KEY (credentials_ref) REFERENCES management.data_source_credential_references(credentials_ref);

--
-- Name: data_source_definitions data_source_definitions_org_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_definitions
    ADD CONSTRAINT data_source_definitions_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: data_source_definitions data_source_definitions_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.data_source_definitions
    ADD CONSTRAINT data_source_definitions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: fleet_planning_policies fleet_planning_policies_active_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.fleet_planning_policies
    ADD CONSTRAINT fleet_planning_policies_active_version_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id, active_version) REFERENCES management.fleet_planning_policy_versions(organization_id, mission_id, fleet_planning_policy_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: fleet_planning_policies fleet_planning_policies_current_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.fleet_planning_policies
    ADD CONSTRAINT fleet_planning_policies_current_version_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id, current_version) REFERENCES management.fleet_planning_policy_versions(organization_id, mission_id, fleet_planning_policy_id, version) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: fleet_planning_policies fleet_planning_policies_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.fleet_planning_policies
    ADD CONSTRAINT fleet_planning_policies_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: fleet_planning_policy_approvals fleet_planning_policy_approvals_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.fleet_planning_policy_approvals
    ADD CONSTRAINT fleet_planning_policy_approvals_version_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id, fleet_planning_policy_version) REFERENCES management.fleet_planning_policy_versions(organization_id, mission_id, fleet_planning_policy_id, version);

--
-- Name: fleet_planning_policy_versions fleet_planning_policy_versions_policy_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.fleet_planning_policy_versions
    ADD CONSTRAINT fleet_planning_policy_versions_policy_fk FOREIGN KEY (organization_id, mission_id, fleet_planning_policy_id) REFERENCES management.fleet_planning_policies(organization_id, mission_id, fleet_planning_policy_id);

--
-- Name: governed_binding_rules governed_binding_rules_binding_set_row_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_binding_rules
    ADD CONSTRAINT governed_binding_rules_binding_set_row_id_fkey FOREIGN KEY (binding_set_row_id) REFERENCES management.governed_binding_sets(id) ON DELETE CASCADE;

--
-- Name: governed_binding_set_members governed_binding_set_members_artifact_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_binding_set_members
    ADD CONSTRAINT governed_binding_set_members_artifact_fkey FOREIGN KEY (organization_id, mission_id, artifact_sha256) REFERENCES management.governed_binding_artifacts(organization_id, mission_id, artifact_sha256) ON DELETE RESTRICT;

--
-- Name: governed_binding_set_members governed_binding_set_members_set_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_binding_set_members
    ADD CONSTRAINT governed_binding_set_members_set_fkey FOREIGN KEY (binding_set_row_id, organization_id, mission_id) REFERENCES management.governed_binding_sets(id, organization_id, mission_id) ON DELETE RESTRICT;

--
-- Name: governed_binding_sets governed_binding_sets_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_binding_sets
    ADD CONSTRAINT governed_binding_sets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: governed_capability_instances governed_capability_instances_binding_set_row_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_capability_instances
    ADD CONSTRAINT governed_capability_instances_binding_set_row_id_fkey FOREIGN KEY (binding_set_row_id) REFERENCES management.governed_binding_sets(id) ON DELETE CASCADE;

--
-- Name: governed_derived_telemetry_definitions governed_derived_telemetry_definitions_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_derived_telemetry_definitions
    ADD CONSTRAINT governed_derived_telemetry_definitions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: governed_packet_definition_fields governed_packet_definition_fields_packet_definition_row_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_packet_definition_fields
    ADD CONSTRAINT governed_packet_definition_fields_packet_definition_row_id_fkey FOREIGN KEY (packet_definition_row_id) REFERENCES management.governed_packet_definitions(id) ON DELETE CASCADE;

--
-- Name: governed_packet_definitions governed_packet_definitions_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.governed_packet_definitions
    ADD CONSTRAINT governed_packet_definitions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: ground_station_availability_windows ground_station_availability_windows_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.ground_station_availability_windows
    ADD CONSTRAINT ground_station_availability_windows_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: ground_stations ground_stations_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.ground_stations
    ADD CONSTRAINT ground_stations_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_change_sets mission_config_change_sets_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_change_sets
    ADD CONSTRAINT mission_config_change_sets_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_changes mission_config_changes_change_set_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_changes
    ADD CONSTRAINT mission_config_changes_change_set_id_fkey FOREIGN KEY (change_set_id) REFERENCES management.mission_config_change_sets(change_set_id) ON DELETE CASCADE;

--
-- Name: mission_config_changes mission_config_changes_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_changes
    ADD CONSTRAINT mission_config_changes_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_heads mission_config_heads_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_heads
    ADD CONSTRAINT mission_config_heads_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_ops mission_config_ops_change_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_ops
    ADD CONSTRAINT mission_config_ops_change_id_fkey FOREIGN KEY (change_id) REFERENCES management.mission_config_changes(change_id) ON DELETE CASCADE;

--
-- Name: mission_config_ops mission_config_ops_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_ops
    ADD CONSTRAINT mission_config_ops_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_reviews mission_config_reviews_change_set_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_reviews
    ADD CONSTRAINT mission_config_reviews_change_set_id_fkey FOREIGN KEY (change_set_id) REFERENCES management.mission_config_change_sets(change_set_id) ON DELETE RESTRICT;

--
-- Name: mission_config_reviews mission_config_reviews_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_reviews
    ADD CONSTRAINT mission_config_reviews_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_revision_entries mission_config_revision_entries_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_revision_entries
    ADD CONSTRAINT mission_config_revision_entries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_config_revision_entries mission_config_revision_entries_revision_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_revision_entries
    ADD CONSTRAINT mission_config_revision_entries_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES management.mission_config_revisions(revision_id) ON DELETE CASCADE;

--
-- Name: mission_config_revisions mission_config_revisions_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_config_revisions
    ADD CONSTRAINT mission_config_revisions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_model_authored_versions mission_model_authored_versions_change_set_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_authored_versions
    ADD CONSTRAINT mission_model_authored_versions_change_set_fk FOREIGN KEY (organization_id, mission_id, change_set_id) REFERENCES management.mission_config_change_sets(organization_id, mission_id, change_set_id);

--
-- Name: mission_model_authored_versions mission_model_authored_versions_layer_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_authored_versions
    ADD CONSTRAINT mission_model_authored_versions_layer_fk FOREIGN KEY (organization_id, mission_id, layer_id) REFERENCES management.mission_model_layers(organization_id, mission_id, layer_id);

--
-- Name: mission_model_authored_versions mission_model_authored_versions_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_authored_versions
    ADD CONSTRAINT mission_model_authored_versions_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_model_authored_versions mission_model_authored_versions_revision_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_authored_versions
    ADD CONSTRAINT mission_model_authored_versions_revision_fk FOREIGN KEY (mission_id, revision_number) REFERENCES management.mission_config_revisions(mission_id, revision_number) DEFERRABLE INITIALLY DEFERRED;

--
-- Name: mission_model_composition_layers mission_model_composition_layers_composition_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_composition_layers
    ADD CONSTRAINT mission_model_composition_layers_composition_fkey FOREIGN KEY (organization_id, mission_id, composition_id) REFERENCES management.mission_model_compositions(organization_id, mission_id, composition_id) ON DELETE RESTRICT;

--
-- Name: mission_model_composition_layers mission_model_composition_layers_layer_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_composition_layers
    ADD CONSTRAINT mission_model_composition_layers_layer_fkey FOREIGN KEY (organization_id, mission_id, layer_id) REFERENCES management.mission_model_layers(organization_id, mission_id, layer_id) ON DELETE RESTRICT;

--
-- Name: mission_model_composition_numbers mission_model_composition_numbers_composition_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_composition_numbers
    ADD CONSTRAINT mission_model_composition_numbers_composition_fkey FOREIGN KEY (organization_id, mission_id, composition_id) REFERENCES management.mission_model_compositions(organization_id, mission_id, composition_id) ON DELETE RESTRICT;

--
-- Name: mission_model_decisions mission_model_decisions_revision_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_decisions
    ADD CONSTRAINT mission_model_decisions_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES management.mission_model_revisions(revision_id) ON DELETE RESTRICT;

--
-- Name: mission_model_diagnostics mission_model_diagnostics_revision_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_diagnostics
    ADD CONSTRAINT mission_model_diagnostics_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES management.mission_model_revisions(revision_id) ON DELETE CASCADE;

--
-- Name: mission_model_effective_revisions mission_model_effective_revisions_composition_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_effective_revisions
    ADD CONSTRAINT mission_model_effective_revisions_composition_fkey FOREIGN KEY (organization_id, mission_id, composition_id) REFERENCES management.mission_model_compositions(organization_id, mission_id, composition_id) ON DELETE RESTRICT;

--
-- Name: mission_model_effective_revisions mission_model_effective_revisions_revision_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_effective_revisions
    ADD CONSTRAINT mission_model_effective_revisions_revision_fkey FOREIGN KEY (organization_id, mission_id, revision_id, compiler_version) REFERENCES management.mission_model_revisions(organization_id, mission_id, revision_id, compiler_version) ON DELETE RESTRICT;

--
-- Name: mission_model_layers mission_model_layers_mission_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_layers
    ADD CONSTRAINT mission_model_layers_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: mission_model_revision_layers mission_model_revision_layers_layer_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_revision_layers
    ADD CONSTRAINT mission_model_revision_layers_layer_id_fkey FOREIGN KEY (layer_id) REFERENCES management.mission_model_layers(layer_id) ON DELETE RESTRICT;

--
-- Name: mission_model_revision_layers mission_model_revision_layers_revision_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_revision_layers
    ADD CONSTRAINT mission_model_revision_layers_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES management.mission_model_revisions(revision_id) ON DELETE CASCADE;

--
-- Name: mission_model_revisions mission_model_revisions_mission_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_revisions
    ADD CONSTRAINT mission_model_revisions_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: mission_model_runtime_plans mission_model_runtime_plans_revision_id_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_model_runtime_plans
    ADD CONSTRAINT mission_model_runtime_plans_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES management.mission_model_revisions(revision_id) ON DELETE CASCADE;

--
-- Name: mission_providers mission_providers_account_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_providers
    ADD CONSTRAINT mission_providers_account_version_fk FOREIGN KEY (organization_id, provider_account_id, provider_account_version) REFERENCES management.provider_account_versions(organization_id, provider_account_id, version);

--
-- Name: mission_providers mission_providers_grant_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_providers
    ADD CONSTRAINT mission_providers_grant_version_fk FOREIGN KEY (organization_id, mission_id, provider_account_grant_id, provider_account_grant_version) REFERENCES management.provider_account_grants(organization_id, mission_id, provider_account_grant_id, version);

--
-- Name: mission_providers mission_providers_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_providers
    ADD CONSTRAINT mission_providers_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_source_endpoints mission_source_endpoints_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_source_endpoints
    ADD CONSTRAINT mission_source_endpoints_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_source_endpoints mission_source_endpoints_spacecraft_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_source_endpoints
    ADD CONSTRAINT mission_source_endpoints_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES management.mission_spacecraft(organization_id, mission_id, spacecraft_id);

--
-- Name: mission_spacecraft mission_spacecraft_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_spacecraft
    ADD CONSTRAINT mission_spacecraft_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_spacecraft_types mission_spacecraft_types_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.mission_spacecraft_types
    ADD CONSTRAINT mission_spacecraft_types_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: provider_account_grants provider_account_grants_account_version_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.provider_account_grants
    ADD CONSTRAINT provider_account_grants_account_version_fk FOREIGN KEY (organization_id, provider_account_id, provider_account_version) REFERENCES management.provider_account_versions(organization_id, provider_account_id, version);

--
-- Name: provider_account_grants provider_account_grants_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.provider_account_grants
    ADD CONSTRAINT provider_account_grants_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: provider_account_versions provider_account_versions_account_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.provider_account_versions
    ADD CONSTRAINT provider_account_versions_account_fk FOREIGN KEY (organization_id, provider_account_id) REFERENCES management.provider_accounts(organization_id, provider_account_id);

--
-- Name: provider_accounts provider_accounts_org_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.provider_accounts
    ADD CONSTRAINT provider_accounts_org_fk FOREIGN KEY (organization_id) REFERENCES platform.organizations(organization_id);

--
-- Name: provider_audit_entries provider_audit_entries_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.provider_audit_entries
    ADD CONSTRAINT provider_audit_entries_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: provider_delivery_certificate_generations provider_delivery_certificate_generations_credential_ref_fkey; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.provider_delivery_certificate_generations
    ADD CONSTRAINT provider_delivery_certificate_generations_credential_ref_fkey FOREIGN KEY (credential_ref) REFERENCES management.provider_delivery_credentials(credential_ref);

--
-- Name: spacecraft_config_overrides spacecraft_config_overrides_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_config_overrides
    ADD CONSTRAINT spacecraft_config_overrides_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: spacecraft_configuration_artifacts spacecraft_configuration_artifacts_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_configuration_artifacts
    ADD CONSTRAINT spacecraft_configuration_artifacts_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: spacecraft_configuration_assignments spacecraft_configuration_assignments_artifact_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_configuration_assignments
    ADD CONSTRAINT spacecraft_configuration_assignments_artifact_fk FOREIGN KEY (organization_id, mission_id, artifact_sha256) REFERENCES management.spacecraft_configuration_artifacts(organization_id, mission_id, sha256);

--
-- Name: spacecraft_configuration_assignments spacecraft_configuration_assignments_spacecraft_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_configuration_assignments
    ADD CONSTRAINT spacecraft_configuration_assignments_spacecraft_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id) REFERENCES management.mission_spacecraft(organization_id, mission_id, spacecraft_id);

--
-- Name: spacecraft_configuration_heads spacecraft_configuration_heads_assignment_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_configuration_heads
    ADD CONSTRAINT spacecraft_configuration_heads_assignment_fk FOREIGN KEY (organization_id, mission_id, spacecraft_id, configuration_revision_id) REFERENCES management.spacecraft_configuration_assignments(organization_id, mission_id, spacecraft_id, configuration_revision_id);

--
-- Name: spacecraft_configuration_review_members spacecraft_configuration_review_members_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_configuration_review_members
    ADD CONSTRAINT spacecraft_configuration_review_members_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: spacecraft_configuration_reviews spacecraft_configuration_reviews_org_mission_fk; Type: FK CONSTRAINT; Schema: management; Owner: -
--

ALTER TABLE ONLY management.spacecraft_configuration_reviews
    ADD CONSTRAINT spacecraft_configuration_reviews_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- PostgreSQL database dump complete
--


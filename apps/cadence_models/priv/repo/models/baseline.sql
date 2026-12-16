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
-- Name: models; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA models;

--
-- Name: cadence_authored_version_applied(); Type: FUNCTION; Schema: models; Owner: -
--

CREATE FUNCTION models.cadence_authored_version_applied() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM fleet.mission_config_change_sets s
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
-- Name: cadence_model_revision_withdrawn_terminal(); Type: FUNCTION; Schema: models; Owner: -
--

CREATE FUNCTION models.cadence_model_revision_withdrawn_terminal() RETURNS trigger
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
-- Name: governed_packet_definition_field_fill_only(); Type: FUNCTION; Schema: models; Owner: -
--

CREATE FUNCTION models.governed_packet_definition_field_fill_only() RETURNS trigger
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
-- Name: governed_packet_definition_immutable(); Type: FUNCTION; Schema: models; Owner: -
--

CREATE FUNCTION models.governed_packet_definition_immutable() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION '% is immutable under its key (#534)', TG_TABLE_NAME;
END;
$$;

--
-- Name: governed_packet_definition_no_truncate(); Type: FUNCTION; Schema: models; Owner: -
--

CREATE FUNCTION models.governed_packet_definition_no_truncate() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION '% is immutable under its key (#534): TRUNCATE refused', TG_TABLE_NAME;
END;
$$;

--
-- Name: mission_model_composition_immutable(); Type: FUNCTION; Schema: models; Owner: -
--

CREATE FUNCTION models.mission_model_composition_immutable() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION '% is immutable (#541)', TG_TABLE_NAME;
END;
$$;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: catalog_artifacts; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.catalog_artifacts (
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
-- Name: catalog_databases; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.catalog_databases (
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
-- Name: catalog_import_runs; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.catalog_import_runs (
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
-- Name: catalog_revisions; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.catalog_revisions (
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
-- Name: governed_packet_definition_fields; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.governed_packet_definition_fields (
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
-- Name: governed_packet_definition_fields_id_seq; Type: SEQUENCE; Schema: models; Owner: -
--

CREATE SEQUENCE models.governed_packet_definition_fields_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_packet_definition_fields_id_seq; Type: SEQUENCE OWNED BY; Schema: models; Owner: -
--

ALTER SEQUENCE models.governed_packet_definition_fields_id_seq OWNED BY models.governed_packet_definition_fields.id;

--
-- Name: governed_packet_definitions; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.governed_packet_definitions (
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
-- Name: governed_packet_definitions_id_seq; Type: SEQUENCE; Schema: models; Owner: -
--

CREATE SEQUENCE models.governed_packet_definitions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

--
-- Name: governed_packet_definitions_id_seq; Type: SEQUENCE OWNED BY; Schema: models; Owner: -
--

ALTER SEQUENCE models.governed_packet_definitions_id_seq OWNED BY models.governed_packet_definitions.id;

--
-- Name: mission_model_authored_versions; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_authored_versions (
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
-- Name: mission_model_comparison_reports; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_comparison_reports (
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
-- Name: mission_model_composition_layers; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_composition_layers (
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
-- Name: mission_model_composition_numbers; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_composition_numbers (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    composition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    number integer NOT NULL,
    inserted_at timestamp without time zone NOT NULL,
    CONSTRAINT mission_model_composition_numbers_positive CHECK ((number > 0))
);

--
-- Name: mission_model_compositions; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_compositions (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    composition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    created_by jsonb NOT NULL,
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: mission_model_diagnostics; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_diagnostics (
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
-- Name: mission_model_effective_revisions; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_effective_revisions (
    organization_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    mission_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    composition_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    authored_head character varying(255),
    compiler_version character varying(255) NOT NULL,
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    inserted_at timestamp without time zone NOT NULL
);

--
-- Name: mission_model_layers; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_layers (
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
-- Name: mission_model_qualification_cases; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_qualification_cases (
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
-- Name: mission_model_revision_layers; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_revision_layers (
    revision_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    layer_id character varying(255) NOT NULL COLLATE pg_catalog."C",
    "position" integer NOT NULL
);

--
-- Name: mission_model_revisions; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_revisions (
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
-- Name: mission_model_runtime_plans; Type: TABLE; Schema: models; Owner: -
--

CREATE TABLE models.mission_model_runtime_plans (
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
-- Name: governed_packet_definition_fields id; Type: DEFAULT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.governed_packet_definition_fields ALTER COLUMN id SET DEFAULT nextval('models.governed_packet_definition_fields_id_seq'::regclass);

--
-- Name: governed_packet_definitions id; Type: DEFAULT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.governed_packet_definitions ALTER COLUMN id SET DEFAULT nextval('models.governed_packet_definitions_id_seq'::regclass);

--
-- Name: catalog_artifacts catalog_artifacts_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_artifacts
    ADD CONSTRAINT catalog_artifacts_pkey PRIMARY KEY (artifact_id);

--
-- Name: catalog_databases catalog_databases_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_databases
    ADD CONSTRAINT catalog_databases_pkey PRIMARY KEY (catalog_database_id);

--
-- Name: catalog_import_runs catalog_import_runs_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_import_runs
    ADD CONSTRAINT catalog_import_runs_pkey PRIMARY KEY (import_run_id);

--
-- Name: catalog_revisions catalog_revisions_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_revisions
    ADD CONSTRAINT catalog_revisions_pkey PRIMARY KEY (catalog_revision_id);

--
-- Name: governed_packet_definition_fields governed_packet_definition_fields_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.governed_packet_definition_fields
    ADD CONSTRAINT governed_packet_definition_fields_pkey PRIMARY KEY (id);

--
-- Name: governed_packet_definitions governed_packet_definitions_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.governed_packet_definitions
    ADD CONSTRAINT governed_packet_definitions_pkey PRIMARY KEY (id);

--
-- Name: mission_model_authored_versions mission_model_authored_versions_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_authored_versions
    ADD CONSTRAINT mission_model_authored_versions_pkey PRIMARY KEY (organization_id, mission_id, version);

--
-- Name: mission_model_comparison_reports mission_model_comparison_reports_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_comparison_reports
    ADD CONSTRAINT mission_model_comparison_reports_pkey PRIMARY KEY (comparison_report_id);

--
-- Name: mission_model_composition_layers mission_model_composition_layers_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_composition_layers
    ADD CONSTRAINT mission_model_composition_layers_pkey PRIMARY KEY (organization_id, mission_id, composition_id, layer_id);

--
-- Name: mission_model_composition_numbers mission_model_composition_numbers_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_composition_numbers
    ADD CONSTRAINT mission_model_composition_numbers_pkey PRIMARY KEY (organization_id, mission_id, composition_id);

--
-- Name: mission_model_compositions mission_model_compositions_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_compositions
    ADD CONSTRAINT mission_model_compositions_pkey PRIMARY KEY (organization_id, mission_id, composition_id);

--
-- Name: mission_model_diagnostics mission_model_diagnostics_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_diagnostics
    ADD CONSTRAINT mission_model_diagnostics_pkey PRIMARY KEY (diagnostic_id);

--
-- Name: mission_model_layers mission_model_layers_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_layers
    ADD CONSTRAINT mission_model_layers_pkey PRIMARY KEY (layer_id);

--
-- Name: mission_model_qualification_cases mission_model_qualification_cases_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_qualification_cases
    ADD CONSTRAINT mission_model_qualification_cases_pkey PRIMARY KEY (qualification_case_id);

--
-- Name: mission_model_revision_layers mission_model_revision_layers_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_revision_layers
    ADD CONSTRAINT mission_model_revision_layers_pkey PRIMARY KEY (revision_id, layer_id);

--
-- Name: mission_model_revisions mission_model_revisions_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_revisions
    ADD CONSTRAINT mission_model_revisions_pkey PRIMARY KEY (revision_id);

--
-- Name: mission_model_runtime_plans mission_model_runtime_plans_pkey; Type: CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_runtime_plans
    ADD CONSTRAINT mission_model_runtime_plans_pkey PRIMARY KEY (revision_id, target);

--
-- Name: catalog_artifacts_mission_id_catalog_database_id_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_artifacts_mission_id_catalog_database_id_index ON models.catalog_artifacts USING btree (mission_id, catalog_database_id);

--
-- Name: catalog_artifacts_mission_id_catalog_family_uploaded_at_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_artifacts_mission_id_catalog_family_uploaded_at_index ON models.catalog_artifacts USING btree (mission_id, catalog_family, uploaded_at);

--
-- Name: catalog_artifacts_mission_id_content_sha256_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_artifacts_mission_id_content_sha256_index ON models.catalog_artifacts USING btree (mission_id, content_sha256);

--
-- Name: catalog_artifacts_organization_id_mission_id_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_artifacts_organization_id_mission_id_index ON models.catalog_artifacts USING btree (organization_id, mission_id);

--
-- Name: catalog_databases_mission_slug_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX catalog_databases_mission_slug_idx ON models.catalog_databases USING btree (organization_id, mission_id, slug);

--
-- Name: catalog_databases_organization_id_mission_id_catalog_family_ind; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_databases_organization_id_mission_id_catalog_family_ind ON models.catalog_databases USING btree (organization_id, mission_id, catalog_family);

--
-- Name: catalog_databases_organization_id_mission_id_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_databases_organization_id_mission_id_index ON models.catalog_databases USING btree (organization_id, mission_id);

--
-- Name: catalog_import_runs_mission_id_artifact_id_started_at_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_import_runs_mission_id_artifact_id_started_at_index ON models.catalog_import_runs USING btree (mission_id, artifact_id, started_at);

--
-- Name: catalog_import_runs_mission_id_catalog_database_id_started_at_i; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_import_runs_mission_id_catalog_database_id_started_at_i ON models.catalog_import_runs USING btree (mission_id, catalog_database_id, started_at);

--
-- Name: catalog_import_runs_mission_id_importer_key_started_at_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_import_runs_mission_id_importer_key_started_at_index ON models.catalog_import_runs USING btree (mission_id, importer_key, started_at);

--
-- Name: catalog_import_runs_mission_id_status_started_at_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_import_runs_mission_id_status_started_at_index ON models.catalog_import_runs USING btree (mission_id, status, started_at);

--
-- Name: catalog_import_runs_organization_id_mission_id_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_import_runs_organization_id_mission_id_index ON models.catalog_import_runs USING btree (organization_id, mission_id);

--
-- Name: catalog_revisions_artifact_id_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_revisions_artifact_id_index ON models.catalog_revisions USING btree (artifact_id);

--
-- Name: catalog_revisions_database_label_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX catalog_revisions_database_label_idx ON models.catalog_revisions USING btree (catalog_database_id, revision_label);

--
-- Name: catalog_revisions_database_number_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX catalog_revisions_database_number_idx ON models.catalog_revisions USING btree (catalog_database_id, revision_number);

--
-- Name: catalog_revisions_import_run_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX catalog_revisions_import_run_idx ON models.catalog_revisions USING btree (import_run_id);

--
-- Name: catalog_revisions_mission_model_revision_id_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_revisions_mission_model_revision_id_index ON models.catalog_revisions USING btree (mission_model_revision_id);

--
-- Name: catalog_revisions_organization_id_mission_id_catalog_database_i; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX catalog_revisions_organization_id_mission_id_catalog_database_i ON models.catalog_revisions USING btree (organization_id, mission_id, catalog_database_id);

--
-- Name: governed_packet_definition_fields_scope_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX governed_packet_definition_fields_scope_idx ON models.governed_packet_definition_fields USING btree (packet_definition_row_id, field_id);

--
-- Name: governed_packet_definitions_scope_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX governed_packet_definitions_scope_idx ON models.governed_packet_definitions USING btree (mission_id, packet_definition_id, version);

--
-- Name: mission_model_authored_versions_change_set_id_index; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_authored_versions_change_set_id_index ON models.mission_model_authored_versions USING btree (change_set_id);

--
-- Name: mission_model_authored_versions_organization_id_mission_id_laye; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_authored_versions_organization_id_mission_id_laye ON models.mission_model_authored_versions USING btree (organization_id, mission_id, layer_id);

--
-- Name: mission_model_comparison_reports_identity_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_comparison_reports_identity_idx ON models.mission_model_comparison_reports USING btree (organization_id, mission_id, candidate_revision_id, binding_set_id, binding_set_version, report_sha256);

--
-- Name: mission_model_comparison_reports_no_binding_identity_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_comparison_reports_no_binding_identity_idx ON models.mission_model_comparison_reports USING btree (organization_id, mission_id, candidate_revision_id, report_sha256) WHERE (binding_set_id IS NULL);

--
-- Name: mission_model_composition_numbers_number_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_composition_numbers_number_idx ON models.mission_model_composition_numbers USING btree (organization_id, mission_id, number);

--
-- Name: mission_model_diagnostics_organization_id_mission_id_code_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX mission_model_diagnostics_organization_id_mission_id_code_index ON models.mission_model_diagnostics USING btree (organization_id, mission_id, code);

--
-- Name: mission_model_diagnostics_revision_id_severity_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX mission_model_diagnostics_revision_id_severity_index ON models.mission_model_diagnostics USING btree (revision_id, severity);

--
-- Name: mission_model_effective_revisions_head_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_effective_revisions_head_idx ON models.mission_model_effective_revisions USING btree (organization_id, mission_id, composition_id, COALESCE(authored_head, ''::character varying), compiler_version);

--
-- Name: mission_model_effective_revisions_revision_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_effective_revisions_revision_idx ON models.mission_model_effective_revisions USING btree (revision_id);

--
-- Name: mission_model_layers_mission_id_content_sha256_index; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_layers_mission_id_content_sha256_index ON models.mission_model_layers USING btree (mission_id, content_sha256);

--
-- Name: mission_model_layers_organization_id_mission_id_inserted_at_ind; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX mission_model_layers_organization_id_mission_id_inserted_at_ind ON models.mission_model_layers USING btree (organization_id, mission_id, inserted_at);

--
-- Name: mission_model_layers_tenant_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_layers_tenant_idx ON models.mission_model_layers USING btree (organization_id, mission_id, layer_id);

--
-- Name: mission_model_qualification_cases_scope_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX mission_model_qualification_cases_scope_idx ON models.mission_model_qualification_cases USING btree (organization_id, mission_id, status);

--
-- Name: mission_model_revision_layers_revision_id_position_index; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_revision_layers_revision_id_position_index ON models.mission_model_revision_layers USING btree (revision_id, "position");

--
-- Name: mission_model_revisions_mission_id_content_sha256_index; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_revisions_mission_id_content_sha256_index ON models.mission_model_revisions USING btree (mission_id, content_sha256);

--
-- Name: mission_model_revisions_organization_id_mission_id_inserted_at_; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX mission_model_revisions_organization_id_mission_id_inserted_at_ ON models.mission_model_revisions USING btree (organization_id, mission_id, inserted_at);

--
-- Name: mission_model_revisions_tenant_idx; Type: INDEX; Schema: models; Owner: -
--

CREATE UNIQUE INDEX mission_model_revisions_tenant_idx ON models.mission_model_revisions USING btree (organization_id, mission_id, revision_id, compiler_version);

--
-- Name: mission_model_runtime_plans_organization_id_mission_id_target_i; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX mission_model_runtime_plans_organization_id_mission_id_target_i ON models.mission_model_runtime_plans USING btree (organization_id, mission_id, target);

--
-- Name: mission_model_runtime_plans_plan_id_index; Type: INDEX; Schema: models; Owner: -
--

CREATE INDEX mission_model_runtime_plans_plan_id_index ON models.mission_model_runtime_plans USING btree (plan_id);

--
-- Name: governed_packet_definition_fields governed_packet_definition_fields_fill_only; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER governed_packet_definition_fields_fill_only BEFORE UPDATE ON models.governed_packet_definition_fields FOR EACH ROW EXECUTE FUNCTION models.governed_packet_definition_field_fill_only();

--
-- Name: governed_packet_definition_fields governed_packet_definition_fields_no_delete; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER governed_packet_definition_fields_no_delete BEFORE DELETE ON models.governed_packet_definition_fields FOR EACH ROW EXECUTE FUNCTION models.governed_packet_definition_immutable();

--
-- Name: governed_packet_definition_fields governed_packet_definition_fields_no_truncate; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER governed_packet_definition_fields_no_truncate BEFORE TRUNCATE ON models.governed_packet_definition_fields FOR EACH STATEMENT EXECUTE FUNCTION models.governed_packet_definition_no_truncate();

--
-- Name: governed_packet_definitions governed_packet_definitions_immutable; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER governed_packet_definitions_immutable BEFORE DELETE OR UPDATE ON models.governed_packet_definitions FOR EACH ROW EXECUTE FUNCTION models.governed_packet_definition_immutable();

--
-- Name: governed_packet_definitions governed_packet_definitions_no_truncate; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER governed_packet_definitions_no_truncate BEFORE TRUNCATE ON models.governed_packet_definitions FOR EACH STATEMENT EXECUTE FUNCTION models.governed_packet_definition_no_truncate();

--
-- Name: mission_model_authored_versions mission_model_authored_versions_append_only_rows; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER mission_model_authored_versions_append_only_rows BEFORE DELETE OR UPDATE ON models.mission_model_authored_versions FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_model_authored_versions mission_model_authored_versions_append_only_truncate; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER mission_model_authored_versions_append_only_truncate BEFORE TRUNCATE ON models.mission_model_authored_versions FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();

--
-- Name: mission_model_authored_versions mission_model_authored_versions_applied; Type: TRIGGER; Schema: models; Owner: -
--

CREATE CONSTRAINT TRIGGER mission_model_authored_versions_applied AFTER INSERT ON models.mission_model_authored_versions DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION models.cadence_authored_version_applied();

--
-- Name: mission_model_composition_layers mission_model_composition_layers_immutable; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER mission_model_composition_layers_immutable BEFORE DELETE OR UPDATE ON models.mission_model_composition_layers FOR EACH ROW EXECUTE FUNCTION models.mission_model_composition_immutable();

--
-- Name: mission_model_composition_layers mission_model_composition_layers_no_truncate; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER mission_model_composition_layers_no_truncate BEFORE TRUNCATE ON models.mission_model_composition_layers FOR EACH STATEMENT EXECUTE FUNCTION models.mission_model_composition_immutable();

--
-- Name: mission_model_composition_numbers mission_model_composition_numbers_immutable; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER mission_model_composition_numbers_immutable BEFORE DELETE OR UPDATE ON models.mission_model_composition_numbers FOR EACH ROW EXECUTE FUNCTION models.mission_model_composition_immutable();

--
-- Name: mission_model_composition_numbers mission_model_composition_numbers_no_truncate; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER mission_model_composition_numbers_no_truncate BEFORE TRUNCATE ON models.mission_model_composition_numbers FOR EACH STATEMENT EXECUTE FUNCTION models.mission_model_composition_immutable();

--
-- Name: mission_model_compositions mission_model_compositions_immutable; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER mission_model_compositions_immutable BEFORE DELETE OR UPDATE ON models.mission_model_compositions FOR EACH ROW EXECUTE FUNCTION models.mission_model_composition_immutable();

--
-- Name: mission_model_compositions mission_model_compositions_no_truncate; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER mission_model_compositions_no_truncate BEFORE TRUNCATE ON models.mission_model_compositions FOR EACH STATEMENT EXECUTE FUNCTION models.mission_model_composition_immutable();

--
-- Name: mission_model_effective_revisions mission_model_effective_revisions_immutable; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER mission_model_effective_revisions_immutable BEFORE DELETE OR UPDATE ON models.mission_model_effective_revisions FOR EACH ROW EXECUTE FUNCTION models.mission_model_composition_immutable();

--
-- Name: mission_model_effective_revisions mission_model_effective_revisions_no_truncate; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER mission_model_effective_revisions_no_truncate BEFORE TRUNCATE ON models.mission_model_effective_revisions FOR EACH STATEMENT EXECUTE FUNCTION models.mission_model_composition_immutable();

--
-- Name: mission_model_revisions mission_model_revisions_withdrawn_terminal; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER mission_model_revisions_withdrawn_terminal BEFORE UPDATE OF status ON models.mission_model_revisions FOR EACH ROW EXECUTE FUNCTION models.cadence_model_revision_withdrawn_terminal();

--
-- Name: governed_packet_definitions sync_organization_id_from_mission; Type: TRIGGER; Schema: models; Owner: -
--

CREATE TRIGGER sync_organization_id_from_mission BEFORE INSERT OR UPDATE OF mission_id, organization_id ON models.governed_packet_definitions FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission();

--
-- Name: catalog_artifacts catalog_artifacts_catalog_database_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_artifacts
    ADD CONSTRAINT catalog_artifacts_catalog_database_id_fkey FOREIGN KEY (catalog_database_id) REFERENCES models.catalog_databases(catalog_database_id);

--
-- Name: catalog_artifacts catalog_artifacts_mission_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_artifacts
    ADD CONSTRAINT catalog_artifacts_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: catalog_databases catalog_databases_mission_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_databases
    ADD CONSTRAINT catalog_databases_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: catalog_import_runs catalog_import_runs_artifact_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_import_runs
    ADD CONSTRAINT catalog_import_runs_artifact_id_fkey FOREIGN KEY (artifact_id) REFERENCES models.catalog_artifacts(artifact_id);

--
-- Name: catalog_import_runs catalog_import_runs_catalog_database_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_import_runs
    ADD CONSTRAINT catalog_import_runs_catalog_database_id_fkey FOREIGN KEY (catalog_database_id) REFERENCES models.catalog_databases(catalog_database_id);

--
-- Name: catalog_import_runs catalog_import_runs_mission_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_import_runs
    ADD CONSTRAINT catalog_import_runs_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: catalog_revisions catalog_revisions_artifact_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_revisions
    ADD CONSTRAINT catalog_revisions_artifact_id_fkey FOREIGN KEY (artifact_id) REFERENCES models.catalog_artifacts(artifact_id);

--
-- Name: catalog_revisions catalog_revisions_catalog_database_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_revisions
    ADD CONSTRAINT catalog_revisions_catalog_database_id_fkey FOREIGN KEY (catalog_database_id) REFERENCES models.catalog_databases(catalog_database_id);

--
-- Name: catalog_revisions catalog_revisions_import_run_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_revisions
    ADD CONSTRAINT catalog_revisions_import_run_id_fkey FOREIGN KEY (import_run_id) REFERENCES models.catalog_import_runs(import_run_id);

--
-- Name: catalog_revisions catalog_revisions_mission_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_revisions
    ADD CONSTRAINT catalog_revisions_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: catalog_revisions catalog_revisions_mission_model_layer_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_revisions
    ADD CONSTRAINT catalog_revisions_mission_model_layer_id_fkey FOREIGN KEY (mission_model_layer_id) REFERENCES models.mission_model_layers(layer_id);

--
-- Name: catalog_revisions catalog_revisions_mission_model_revision_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.catalog_revisions
    ADD CONSTRAINT catalog_revisions_mission_model_revision_id_fkey FOREIGN KEY (mission_model_revision_id) REFERENCES models.mission_model_revisions(revision_id);

--
-- Name: governed_packet_definition_fields governed_packet_definition_fields_packet_definition_row_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.governed_packet_definition_fields
    ADD CONSTRAINT governed_packet_definition_fields_packet_definition_row_id_fkey FOREIGN KEY (packet_definition_row_id) REFERENCES models.governed_packet_definitions(id) ON DELETE CASCADE;

--
-- Name: governed_packet_definitions governed_packet_definitions_org_mission_fk; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.governed_packet_definitions
    ADD CONSTRAINT governed_packet_definitions_org_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_model_authored_versions mission_model_authored_versions_layer_fk; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_authored_versions
    ADD CONSTRAINT mission_model_authored_versions_layer_fk FOREIGN KEY (organization_id, mission_id, layer_id) REFERENCES models.mission_model_layers(organization_id, mission_id, layer_id);

--
-- Name: mission_model_authored_versions mission_model_authored_versions_mission_fk; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_authored_versions
    ADD CONSTRAINT mission_model_authored_versions_mission_fk FOREIGN KEY (organization_id, mission_id) REFERENCES platform.missions(organization_id, mission_id);

--
-- Name: mission_model_composition_layers mission_model_composition_layers_composition_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_composition_layers
    ADD CONSTRAINT mission_model_composition_layers_composition_fkey FOREIGN KEY (organization_id, mission_id, composition_id) REFERENCES models.mission_model_compositions(organization_id, mission_id, composition_id) ON DELETE RESTRICT;

--
-- Name: mission_model_composition_layers mission_model_composition_layers_layer_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_composition_layers
    ADD CONSTRAINT mission_model_composition_layers_layer_fkey FOREIGN KEY (organization_id, mission_id, layer_id) REFERENCES models.mission_model_layers(organization_id, mission_id, layer_id) ON DELETE RESTRICT;

--
-- Name: mission_model_composition_numbers mission_model_composition_numbers_composition_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_composition_numbers
    ADD CONSTRAINT mission_model_composition_numbers_composition_fkey FOREIGN KEY (organization_id, mission_id, composition_id) REFERENCES models.mission_model_compositions(organization_id, mission_id, composition_id) ON DELETE RESTRICT;

--
-- Name: mission_model_diagnostics mission_model_diagnostics_revision_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_diagnostics
    ADD CONSTRAINT mission_model_diagnostics_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES models.mission_model_revisions(revision_id) ON DELETE CASCADE;

--
-- Name: mission_model_effective_revisions mission_model_effective_revisions_composition_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_effective_revisions
    ADD CONSTRAINT mission_model_effective_revisions_composition_fkey FOREIGN KEY (organization_id, mission_id, composition_id) REFERENCES models.mission_model_compositions(organization_id, mission_id, composition_id) ON DELETE RESTRICT;

--
-- Name: mission_model_effective_revisions mission_model_effective_revisions_revision_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_effective_revisions
    ADD CONSTRAINT mission_model_effective_revisions_revision_fkey FOREIGN KEY (organization_id, mission_id, revision_id, compiler_version) REFERENCES models.mission_model_revisions(organization_id, mission_id, revision_id, compiler_version) ON DELETE RESTRICT;

--
-- Name: mission_model_layers mission_model_layers_mission_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_layers
    ADD CONSTRAINT mission_model_layers_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: mission_model_revision_layers mission_model_revision_layers_layer_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_revision_layers
    ADD CONSTRAINT mission_model_revision_layers_layer_id_fkey FOREIGN KEY (layer_id) REFERENCES models.mission_model_layers(layer_id) ON DELETE RESTRICT;

--
-- Name: mission_model_revision_layers mission_model_revision_layers_revision_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_revision_layers
    ADD CONSTRAINT mission_model_revision_layers_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES models.mission_model_revisions(revision_id) ON DELETE CASCADE;

--
-- Name: mission_model_revisions mission_model_revisions_mission_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_revisions
    ADD CONSTRAINT mission_model_revisions_mission_id_fkey FOREIGN KEY (mission_id) REFERENCES platform.missions(mission_id);

--
-- Name: mission_model_runtime_plans mission_model_runtime_plans_revision_id_fkey; Type: FK CONSTRAINT; Schema: models; Owner: -
--

ALTER TABLE ONLY models.mission_model_runtime_plans
    ADD CONSTRAINT mission_model_runtime_plans_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES models.mission_model_revisions(revision_id) ON DELETE CASCADE;

--
-- PostgreSQL database dump complete
--


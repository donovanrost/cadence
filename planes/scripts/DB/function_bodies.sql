-- Trigger-function bodies after the move: no search_path resolves a table name, so each table and
-- function a body names carries its owner's schema (DEC-ORCH-25.8).
CREATE OR REPLACE FUNCTION management.cadence_authored_version_applied() RETURNS trigger
    LANGUAGE plpgsql
    AS $function$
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
$function$;

CREATE OR REPLACE FUNCTION platform.cadence_decision_record_append_only() RETURNS trigger
    LANGUAGE plpgsql
    AS $function$
BEGIN
  IF platform.cadence_decision_record_purge_allowed(current_database()) THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    IF TG_OP = 'UPDATE' THEN RETURN NEW; END IF;
    RETURN NULL;
  END IF;
  RAISE EXCEPTION 'decision records are append-only: % on % refused', TG_OP, TG_TABLE_NAME
    USING ERRCODE = 'raise_exception';
END;
$function$;

CREATE OR REPLACE FUNCTION platform.cadence_sync_organization_id_from_mission() RETURNS trigger
    LANGUAGE plpgsql
    AS $function$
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
$function$;

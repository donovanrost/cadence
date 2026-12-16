-- Trigger-function bodies after the move: no search_path resolves a table name, so each table a body
-- names carries its owner's schema. Only this body names a table of another area: the authored version
-- (Models) is valid only as the revision of an applied monitoring change set (Fleet).
CREATE OR REPLACE FUNCTION models.cadence_authored_version_applied() RETURNS trigger
    LANGUAGE plpgsql
    AS $function$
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
$function$;

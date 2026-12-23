-- Ages the REST seed: moves the "past fact" timestamp columns of every product table back by :days
-- days (psql -v days=30), so the fleet, catalog and activations exist before the first day of history.
-- Columns are discovered from information_schema; only names that record something that happened are
-- moved. Validity, deadline, window and orbit columns (expires_at, valid_*, active_*, horizon_*, aos,
-- los, epoch, next_*, lease_*) and whole tables of credentials, sessions and predicted passes stay
-- (see docs/how-to/aged-snapshots-and-timing-sweeps.md). Triggers are bypassed (session_replication_role) because some tables are
-- immutable by trigger; nothing else is touched.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL session_replication_role = replica;
SELECT set_config('aged.days', :'days', true);
DO $$
DECLARE
  r record;
  shifted bigint := 0;
  days integer := current_setting('aged.days')::integer;
  n bigint;
BEGIN
  FOR r IN
    SELECT c.table_schema, c.table_name, c.column_name
    FROM information_schema.columns c
    JOIN information_schema.tables t USING (table_schema, table_name)
    WHERE t.table_type = 'BASE TABLE'
      AND c.data_type LIKE 'timestamp%'
      AND c.table_schema IN ('platform','fleet','models','data_connections','ground_network','contact_planning','workspace','telemetry','contacts','commanding','mission_runtime')
      AND c.column_name ~ '^(inserted_at|updated_at|created_at|decided_at|approved_at|activated_at|applied_at|submitted_at|recorded_at|occurred_at|started_at|completed_at|granted_at|proposed_at|resolved_at|rejected_at|registered_at|captured_at|published_at|uploaded_at|saved_at|staged_at|built_at|materialized_at|computed_at|requested_at|confirmed_at|superseded_at|disabled_at|retired_at|revoked_at|withdrawn_at|first_seen_at|lifecycle_changed_at|archived_at|aborted_at)$'
      AND (c.table_schema || '.' || c.table_name) NOT IN (
        'platform.user_session_tokens', 'platform.background_jobs',
        'ground_network.provider_credentials', 'ground_network.provider_delivery_certificate_generations',
        'ground_network.provider_delivery_credentials', 'ground_network.predicted_passes')
    ORDER BY 1, 2, 3
  LOOP
    EXECUTE format('UPDATE %I.%I SET %I = %I - make_interval(days => %s) WHERE %I IS NOT NULL',
      r.table_schema, r.table_name, r.column_name, r.column_name, days, r.column_name);
    GET DIAGNOSTICS n = ROW_COUNT;
    shifted := shifted + n;
  END LOOP;
  RAISE NOTICE 'shifted % values by -% days', shifted, days;
END
$$;
COMMIT;

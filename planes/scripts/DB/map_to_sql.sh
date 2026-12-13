#!/usr/bin/env bash
# Prints the SQL that turns a database migrated by the pre-DB tree (everything in `public`) into the
# per-layer schema layout of planes/nodes/S0-schema-map.tsv (DEC-ORCH-25.3, 25.8):
#   schemas, drops of the two orphans, the two renames (with their indexes, constraints and
#   sequences), SET SCHEMA for every table, the 13 trigger functions, qualified function bodies.
# Usage: map_to_sql.sh > map.sql
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
map="$here/../../nodes/S0-schema-map.tsv"

echo "BEGIN;"
echo "CREATE SCHEMA platform; CREATE SCHEMA management; CREATE SCHEMA data; CREATE SCHEMA control; CREATE SCHEMA reads;"

# Drops first (the dashboard orphan holds an FK to ops_dashboards).
awk -F'\t' 'NR > 1 && $5 == "drop" { printf "DROP TABLE public.%s;\n", $1 }' "$map"

# Renames: the table, then every index, constraint and sequence that carries the old name as a prefix.
awk -F'\t' 'NR > 1 && $5 == "rename" { print $1 "\t" $4 }' "$map" | while IFS=$'\t' read -r old new; do
  cat <<SQL
ALTER TABLE public.$old RENAME TO $new;
DO \$\$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.conname, c.conrelid::regclass AS rel FROM pg_constraint c
           WHERE c.conrelid = 'public.$new'::regclass AND c.conname LIKE '${old}\_%' LOOP
    EXECUTE format('ALTER TABLE %s RENAME CONSTRAINT %I TO %I', r.rel, r.conname,
                   regexp_replace(r.conname, '^$old', '$new'));
  END LOOP;
  FOR r IN SELECT i.indexname FROM pg_indexes i
           WHERE i.schemaname = 'public' AND i.tablename = '$new' AND i.indexname LIKE '${old}\_%' LOOP
    EXECUTE format('ALTER INDEX public.%I RENAME TO %I', r.indexname,
                   regexp_replace(r.indexname, '^$old', '$new'));
  END LOOP;
  FOR r IN SELECT s.relname FROM pg_class s WHERE s.relkind = 'S' AND s.relnamespace = 'public'::regnamespace
           AND s.relname LIKE '${old}\_%' LOOP
    EXECUTE format('ALTER SEQUENCE public.%I RENAME TO %I', r.relname,
                   regexp_replace(r.relname, '^$old', '$new'));
  END LOOP;
END \$\$;
SQL
done

# Platform functions first, so SET SCHEMA of the tables can follow.
for f in cadence_sync_organization_id_from_mission cadence_decision_record_append_only \
         cadence_decision_record_purge_allowed cadence_mission_scope_immutable; do
  echo "ALTER FUNCTION public.$f($( [ "$f" = cadence_decision_record_purge_allowed ] && echo text )) SET SCHEMA platform;"
done
for f in governed_binding_insert_only governed_binding_set_storage_immutable \
         governed_packet_definition_field_fill_only governed_packet_definition_immutable \
         governed_packet_definition_no_truncate mission_model_composition_immutable \
         cadence_provider_delivery_terminal cadence_authored_version_applied \
         cadence_model_revision_withdrawn_terminal; do
  echo "ALTER FUNCTION public.$f() SET SCHEMA management;"
done

# Every table (the renamed ones by their new name, the dropped ones are gone).
awk -F'\t' 'NR > 1 && $5 != "drop" { printf "ALTER TABLE public.%s SET SCHEMA %s;\n", ($5 == "rename" ? $4 : $1), $2 }' "$map"

# Function bodies that name a table: qualify them with the owner's schema.
cat "$here/function_bodies.sql"
echo "COMMIT;"

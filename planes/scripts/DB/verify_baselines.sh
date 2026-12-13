#!/usr/bin/env bash
# Faithfulness check of the five per-layer baselines (S0 design 6.1 step 5, DEC-ORCH-25).
#
#   1. OLD      the pre-squash tree (OLD_REF): its 55 migrations on an empty database, all in `public`.
#   2. EXPECTED OLD after planes/scripts/DB/map_to_sql.sh (per-layer schemas, the two renames, the two
#               orphan drops, the 13 functions moved, three function bodies qualified).
#   3. NEW      an empty database migrated by the committed per-layer baselines.
#
# Checks (any difference fails):
#   A. pg_dump -s of NEW == pg_dump -s of EXPECTED, byte for byte.
#   B. A catalog listing (tables, columns with type/null/default/collation, constraints, indexes,
#      triggers, functions, sequences) of OLD and NEW is equal once schema qualifiers are stripped,
#      the two renames are applied to OLD and the two dropped tables are removed from it. This is the
#      "equal modulo qualification, renames and drops" claim, with no map step in between.
#   C. Placement: every NEW table is in the schema S0-schema-map.tsv names, `public` holds only
#      schema_migrations, and the platform/management functions are where DEC-ORCH-25.8 puts them.
#
# Usage: planes/scripts/DB/verify_baselines.sh   (exit 0 and "verify_baselines: OK" when clean)
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

work="$(mktemp -d)"
trap 'rm -rf "$work"; for d in cadence_db_old cadence_db_expected cadence_db_new; do psql -d postgres -qc "DROP DATABASE IF EXISTS $d" >/dev/null 2>&1 || true; done' EXIT

echo "1. OLD: migrating the pre-squash tree ($OLD_REF)"
old_db cadence_db_old
echo "2. EXPECTED: applying the schema map"
fresh_db cadence_db_expected cadence_db_old
map_db cadence_db_expected
echo "3. NEW: migrating the per-layer baselines"
fresh_db cadence_db_new
paths=()
for layer in $LAYERS; do paths+=("$ROOT/apps/cadence/priv/repo/$layer/migrations"); done
migrate cadence_db_new "${paths[@]}"

status=0

echo "A. pg_dump -s: NEW vs EXPECTED"
pg_dump -s --no-owner --no-privileges cadence_db_expected > "$work/expected.sql"
pg_dump -s --no-owner --no-privileges cadence_db_new > "$work/new.sql"
if diff -u "$work/expected.sql" "$work/new.sql" > "$work/a.diff"; then echo "   identical"
else echo "   DIFFERENT"; head -60 "$work/a.diff"; status=1; fi

echo "B. catalog: OLD vs NEW modulo qualification, renames, drops"
strip='s/\b(public|platform|management|data|control|reads)\.//g'
rename='s/\bops_dashboards/dashboards/g; s/\bcomms_ground_stations/ground_stations/g'
orphans='ops_fleet_policy_recoveries|dashboard_runtime_invalidation_decision'
psql -d cadence_db_old -X -q -f "$DB_SCRIPTS/catalog.sql" | perl -pe "$strip" \
  | grep -Ev "$orphans" \
  | perl -pe "$rename" | sort > "$work/old.cat"
psql -d cadence_db_new -X -q -f "$DB_SCRIPTS/catalog.sql" | perl -pe "$strip" | sort > "$work/new.cat"
if diff -u "$work/old.cat" "$work/new.cat" > "$work/b.diff"; then echo "   identical ($(wc -l < "$work/new.cat") facts)"
else echo "   DIFFERENT"; head -60 "$work/b.diff"; status=1; fi

echo "C. placement"
awk -F'\t' 'NR > 1 && $5 != "drop" { print $2 "|" ($5 == "rename" ? $4 : $1) }' \
  "$DB_SCRIPTS/../../nodes/S0-schema-map.tsv" | sort > "$work/placement.want"
psql -d cadence_db_new -Atc "SELECT schemaname || '|' || tablename FROM pg_tables
  WHERE schemaname NOT IN ('pg_catalog', 'information_schema', 'public')" | sort > "$work/placement.got"
if diff -u "$work/placement.want" "$work/placement.got" > "$work/c.diff"; then
  echo "   $(wc -l < "$work/placement.got") tables in their layer schema"
else echo "   DIFFERENT"; head -40 "$work/c.diff"; status=1; fi
public="$(psql -d cadence_db_new -Atc "SELECT string_agg(tablename, ',') FROM pg_tables WHERE schemaname = 'public'")"
[ "$public" = "schema_migrations" ] || { echo "   public holds: $public"; status=1; }
funcs="$(psql -d cadence_db_new -Atc "SELECT nspname || ':' || count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = pronamespace
  WHERE nspname NOT IN ('pg_catalog', 'information_schema') GROUP BY nspname ORDER BY 1" | tr '\n' ' ')"
[ "$funcs" = "management:9 platform:4 " ] || { echo "   functions: $funcs"; status=1; }

[ "$status" -eq 0 ] && echo "verify_baselines: OK" || echo "verify_baselines: FAILED"
exit "$status"

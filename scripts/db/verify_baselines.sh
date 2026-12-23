#!/usr/bin/env bash
# Check of the per-area baselines (ADR-026 section 7, DB node).
#
# Default run: check D only, the live check. For every area app, a database migrated by only that app's
# stack takes all of its baselines and migrations (nothing names a table of an area outside the stack).
#
# --adr026-proof: also runs A-C, the one-off proof that the baselines are faithful to the pre-ADR-026
# per-layer tree. They compare against a frozen ref (OLD_REF), so every migration added after ADR-026 shows
# up as a difference: they are history, not a gate (BUG-ORCH-14).
#
#   1. OLD      the per-layer tree (OLD_REF): its five baselines and later migrations on an empty database.
#   2. EXPECTED OLD after scripts/db/map_to_sql.sh (area schemas, tables, views and functions moved).
#   3. NEW      an empty database migrated by the committed per-area baselines.
#
# Checks of --adr026-proof (any difference fails):
#   A. pg_dump -s of NEW == pg_dump -s of EXPECTED, byte for byte.
#   B. A catalog listing (tables, columns with type/null/default/collation, constraints, indexes,
#      triggers, functions, sequences, views) of OLD and NEW is equal once schema qualifiers are
#      stripped: "equal modulo qualification", with no map step in between.
#   C. Placement: every NEW table and view is in the schema schema_map.tsv names, `public` holds only
#      schema_migrations, every function is in the schema function_map.tsv names, and no trigger calls
#      a function of another area's schema (a platform function may be called from anywhere).
# Check of the default run:
#   D. Stacks: for every area app, a database migrated by only that app's stack (its own baseline and
#      those of its transitive dependencies, as Repo.migration_paths/0 finds them in a test run) takes
#      all of them: no baseline names a table of an area outside its stack.
#
# Usage: scripts/db/verify_baselines.sh [--adr026-proof]   (exit 0 and "verify_baselines: OK" when clean)
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

proof=false
case "${1:-}" in
  "") ;;
  --adr026-proof) proof=true ;;
  *) echo "usage: $0 [--adr026-proof]" >&2; exit 2 ;;
esac

work="$(mktemp -d)"
trap 'rm -rf "$work"; for d in cadence_db_old_$$ cadence_db_expected_$$ cadence_db_new_$$ cadence_db_stack_$$; do psql -d postgres -qc "DROP DATABASE IF EXISTS $d" >/dev/null 2>&1 || true; done' EXIT

status=0

if [ "$proof" = true ]; then
  echo "1. OLD: migrating the per-layer tree ($OLD_REF)"
  old_db cadence_db_old_$$
  echo "2. EXPECTED: applying the schema map"
  fresh_db cadence_db_expected_$$ cadence_db_old_$$
  map_db cadence_db_expected_$$
  echo "3. NEW: migrating the per-area baselines"
  fresh_db cadence_db_new_$$
  paths=()
  for area in $AREAS; do paths+=("$(area_dir "$area")/migrations"); done
  migrate cadence_db_new_$$ "${paths[@]}"

  echo "A. pg_dump -s: NEW vs EXPECTED"
  pg_dump -s --no-owner --no-privileges cadence_db_expected_$$ > "$work/expected.sql"
  pg_dump -s --no-owner --no-privileges cadence_db_new_$$ > "$work/new.sql"
  if diff -u "$work/expected.sql" "$work/new.sql" > "$work/a.diff"; then echo "   identical"
  else echo "   DIFFERENT"; head -60 "$work/a.diff"; status=1; fi

  echo "B. catalog: OLD vs NEW modulo qualification"
  strip='s/\b(platform|management|data|control|reads|mission_runtime|models|fleet|data_connections|ground_network|contacts|contact_planning|telemetry|commanding|workspace)\.//g'
  psql -d cadence_db_old_$$ -X -q -f "$DB_SCRIPTS/catalog.sql" | perl -pe "$strip" | sort > "$work/old.cat"
  psql -d cadence_db_new_$$ -X -q -f "$DB_SCRIPTS/catalog.sql" | perl -pe "$strip" | sort > "$work/new.cat"
  if diff -u "$work/old.cat" "$work/new.cat" > "$work/b.diff"; then echo "   identical ($(wc -l < "$work/new.cat") facts)"
  else echo "   DIFFERENT"; head -60 "$work/b.diff"; status=1; fi

  echo "C. placement"
  awk -F'\t' 'NR > 1 { print $2 "|" $1 }' "$DB_SCRIPTS/schema_map.tsv" | sort > "$work/placement.want"
  psql -d cadence_db_new_$$ -Atc "SELECT schemaname || '|' || tablename FROM pg_tables
    WHERE schemaname NOT IN ('pg_catalog', 'information_schema', 'public')
    UNION ALL SELECT schemaname || '|' || viewname FROM pg_views
    WHERE schemaname NOT IN ('pg_catalog', 'information_schema', 'public')" | sort > "$work/placement.got"
  if diff -u "$work/placement.want" "$work/placement.got" > "$work/c.diff"; then
    echo "   $(wc -l < "$work/placement.got") tables and views in their area schema"
  else echo "   DIFFERENT"; head -40 "$work/c.diff"; status=1; fi
  public="$(psql -d cadence_db_new_$$ -Atc "SELECT string_agg(tablename, ',') FROM pg_tables WHERE schemaname = 'public'")"
  [ "$public" = "schema_migrations" ] || { echo "   public holds: $public"; status=1; }
  awk -F'\t' 'NR > 1 { print $2 "|" $1 }' "$DB_SCRIPTS/function_map.tsv" | sort > "$work/functions.want"
  psql -d cadence_db_new_$$ -Atc "SELECT n.nspname || '|' || p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')" | sort > "$work/functions.got"
  if diff -u "$work/functions.want" "$work/functions.got" > "$work/c2.diff"; then echo "   $(wc -l < "$work/functions.got") functions in their area schema"
  else echo "   functions DIFFERENT"; head -40 "$work/c2.diff"; status=1; fi
  foreign="$(psql -d cadence_db_new_$$ -Atc "SELECT c.relname || ' calls ' || fn.nspname || '.' || p.proname
    FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace cn ON cn.oid = c.relnamespace
    JOIN pg_proc p ON p.oid = t.tgfoid JOIN pg_namespace fn ON fn.oid = p.pronamespace
    WHERE NOT t.tgisinternal AND fn.nspname NOT IN ('platform', cn.nspname)")"
  [ -z "$foreign" ] || { echo "   triggers calling another area's function: $foreign"; status=1; }

fi

echo "D. stacks: each area app's own and upstream baselines migrate alone"
for area in $AREAS; do
  paths=(); stack="$(stack_of "$area" | tr '\n' ' ')"
  for a in $stack; do paths+=("$(area_dir "$a")/migrations"); done
  fresh_db cadence_db_stack_$$
  if out="$(migrate cadence_db_stack_$$ "${paths[@]}" 2>&1)"; then echo "   $area: $stack"
  else echo "   $area: FAILED on stack $stack"; echo "$out" | tail -8; status=1; fi
done

[ "$status" -eq 0 ] && echo "verify_baselines: OK" || echo "verify_baselines: FAILED"
exit "$status"

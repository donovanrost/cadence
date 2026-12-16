#!/usr/bin/env bash
# Shared helpers for generate_baselines.sh and verify_baselines.sh (DB node, ADR-026 section 7).
# Needs: psql/pg_dump on PATH, mise, a local Postgres (PGHOST/PGUSER default localhost/postgres).
set -euo pipefail

DB_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DB_SCRIPTS/../.." && pwd)"
export PGOPTIONS="-c client_min_messages=warning"
export PGHOST="${PGHOST:-localhost}" PGUSER="${PGUSER:-postgres}" PGPASSWORD="${PGPASSWORD:-postgres}"
# The last commit whose apps/cadence_platform/priv/repo holds the five per-layer baselines (and the two
# migrations after them) that the per-area baselines are derived from.
OLD_REF="${OLD_REF:-e26296bab}"
OLD_LAYERS="platform management data control reads"
# The areas that own tables, in baseline order: every foreign key of a table points at a table of the same
# area or an earlier one, except the few "late" keys (generate_baselines.sh) that the later area's baseline adds.
AREAS="platform mission_runtime models fleet data_connections ground_network contacts contact_planning telemetry commanding workspace"

fresh_db() { # name [template]
  psql -d postgres -qc "DROP DATABASE IF EXISTS \"$1\"" >/dev/null
  if [ -n "${2:-}" ]; then psql -d postgres -qc "CREATE DATABASE \"$1\" TEMPLATE \"$2\"" >/dev/null
  else psql -d postgres -qc "CREATE DATABASE \"$1\"" >/dev/null; fi
}

# migrate <db> <path>...: runs the migrations of the given paths (in version order) on <db>.
migrate() {
  local db="$1"; shift
  (cd "$ROOT/apps/cadence_platform" && MIX_ENV=test VERIFY_DB="$db" mise exec -- mix run --no-start \
    "$DB_SCRIPTS/migrate.exs" "$@")
}

# area_dir <area>: the directory of an area's baseline (`priv/repo/<area>` of its app).
area_dir() { echo "$ROOT/apps/cadence_$1/priv/repo/$1"; }

# old_db <name>: a database migrated by the per-layer tree at OLD_REF (platform, management, data,
# control, reads schemas).
old_db() {
  local name="$1" tmp layer paths=()
  tmp="$(mktemp -d)"
  (cd "$ROOT" && git archive "$OLD_REF" apps/cadence_platform/priv/repo | tar -x -C "$tmp")
  for layer in $OLD_LAYERS; do paths+=("$tmp/apps/cadence_platform/priv/repo/$layer/migrations"); done
  fresh_db "$name"
  migrate "$name" "${paths[@]}"
  rm -rf "$tmp"
}

# map_db <name>: applies schema_map.tsv and function_map.tsv to an old (per-layer) database.
map_db() {
  "$DB_SCRIPTS/map_to_sql.sh" | psql -d "$1" -v ON_ERROR_STOP=1 -q
}

# schema_index <schema>: its position in AREAS.
schema_index() {
  local i=0 a
  for a in $AREAS; do
    if [ "$a" = "$1" ]; then echo "$i"; return; fi
    i=$((i + 1))
  done
  echo "unknown area $1" >&2; return 1
}

# stack_of <area>: the areas whose baselines the test database of <area>'s app holds (the area and the
# areas of its transitive dependencies in apps/*/mix.exs), in AREAS order.
stack_of() {
  local todo="$1" seen=" " cur dep a
  while [ -n "$todo" ]; do
    todo="${todo# }"
    cur="${todo%% *}"; todo="${todo#"$cur"}"
    [ -n "$cur" ] || continue
    case "$seen" in *" $cur "*) continue ;; esac
    seen="$seen$cur "
    for dep in $(grep -o '{:cadence_[a-z_]*' "$ROOT/apps/cadence_$cur/mix.exs" | sed 's/{:cadence_//'); do
      if [ -n "$dep" ] && [ -d "$ROOT/apps/cadence_$dep" ]; then todo="$todo $dep"; fi
    done
  done
  for a in $AREAS; do case "$seen" in *" $a "*) echo "$a" ;; esac; done
}

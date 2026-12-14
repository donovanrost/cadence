#!/usr/bin/env bash
# Shared helpers for generate_baselines.sh and verify_baselines.sh (DB node).
# Needs: psql/pg_dump on PATH, mise, a local Postgres (PGHOST/PGUSER default localhost/postgres).
set -euo pipefail

DB_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DB_SCRIPTS/../.." && pwd)"
export PGOPTIONS="-c client_min_messages=warning"
export PGHOST="${PGHOST:-localhost}" PGUSER="${PGUSER:-postgres}" PGPASSWORD="${PGPASSWORD:-postgres}"
# The last commit whose apps/cadence/priv/repo holds the 55 pre-squash migrations and baseline.sql.
OLD_REF="${OLD_REF:-d6728975f}"
LAYERS="platform management data control reads"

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

# old_db <name>: a database migrated by the pre-DB tree (everything in `public`).
old_db() {
  local name="$1" tmp
  tmp="$(mktemp -d)"
  (cd "$ROOT" && git archive "$OLD_REF" apps/cadence/priv/repo | tar -x -C "$tmp")
  fresh_db "$name"
  migrate "$name" "$tmp/apps/cadence/priv/repo/migrations"
  rm -rf "$tmp"
}

# map_db <name>: applies schema_map.tsv to an old database.
map_db() {
  "$DB_SCRIPTS/map_to_sql.sh" | psql -d "$1" -v ON_ERROR_STOP=1 -q
}

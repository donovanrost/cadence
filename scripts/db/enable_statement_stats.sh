#!/usr/bin/env bash
# Turn on pg_stat_statements and auto_explain on the shared local Postgres (QA node D4).
#
#   scripts/db/enable_statement_stats.sh                  print the plan (read-only SHOW queries only)
#   scripts/db/enable_statement_stats.sh --apply          apply it: ALTER SYSTEM, clean restart, extension, verify
#   scripts/db/enable_statement_stats.sh --revert         print the revert plan
#   scripts/db/enable_statement_stats.sh --revert --apply apply the revert
#
# THIS RESTARTS THE SHARED POSTGRES (every worktree's stack and test run loses its connections for a
# few seconds; pools reconnect). Run it in a quiet window, from the orchestrator, never from a node.
# Nothing is changed without --apply.
#
# The restart is `pg_ctl stop -m fast`, never `brew services stop` (launchd kills a server with client
# pools attached uncleanly). Homebrew's launchd job (sh.brew.postgresql@14) has KeepAlive, so it normally
# starts the server again by itself; if it has not within RESTART_WAIT seconds the script kicks the job
# (`launchctl kickstart`), and only as a last resort starts the server with `pg_ctl start`.
#
# Environment (all optional):
#   PGHOST/PGPORT/PGUSER/PGDATABASE  connection (default: local socket, current user, database postgres)
#   PGDATA        data directory (default: SHOW data_directory)
#   PG_LOG        server log, where auto_explain output lands (default /opt/homebrew/var/log/postgresql@14.log)
#   LAUNCHD_JOB   launchd label (default sh.brew.postgresql@14)
#   RESTART_CMD   replaces the whole stop/start step (used to test against a Docker Postgres:
#                 RESTART_CMD='docker restart NAME' PG_LOG_CMD='docker logs --tail 400 NAME 2>&1')
#   PG_LOG_CMD    command that prints the recent server log (default: tail -n 400 "$PG_LOG")
#   RESTART_WAIT  seconds to wait for the server after the stop (default 15)
set -euo pipefail

PRELOAD="pg_stat_statements,auto_explain"
LOG_MIN_DURATION="200ms"
# pg_stat_statements.max (default 5000) can only change with a restart. The enable step leaves it alone
# unless STATS_MAX is set, in which case it costs a second restart.
STATS_MAX="${STATS_MAX:-}"
ADMIN_DB="${PGDATABASE:-postgres}"
PG_LOG="${PG_LOG:-/opt/homebrew/var/log/postgresql@14.log}"
LAUNCHD_JOB="${LAUNCHD_JOB:-sh.brew.postgresql@14}"
RESTART_WAIT="${RESTART_WAIT:-15}"

apply=0
revert=0
for arg in "$@"; do
  case "$arg" in
    --apply) apply=1 ;;
    --revert) revert=1 ;;
    -h | --help) sed -n '2,29p' "$0"; exit 0 ;;
    *) echo "unknown argument: $arg (see --help)" >&2; exit 2 ;;
  esac
done

q() { psql -X -qAt -d "$ADMIN_DB" -v ON_ERROR_STOP=1 "$@"; }
say() { printf '%s\n' "$*"; }

show_current() {
  say "Current settings (read-only):"
  for s in shared_preload_libraries pg_stat_statements.max pg_stat_statements.track \
    auto_explain.log_min_duration compute_query_id logging_collector log_destination data_directory; do
    printf '  %-34s %s\n' "$s" "$(q -c "select coalesce((select setting from pg_settings where name='$s'), '(not set: library not loaded)')")"
  done
}

PGDATA="${PGDATA:-$(q -c 'show data_directory')}"

# ALTER SYSTEM refuses pg_stat_statements.* / auto_explain.* until the libraries are preloaded, so the
# preload line goes first, then a restart, then the rest (all reloadable).
# Unquoted list: ALTER SYSTEM ... = 'a,b' would be written as ONE library name "a,b" and the server would
# refuse to start (found in the Docker test).
apply_preload_statement() { echo "ALTER SYSTEM SET shared_preload_libraries = ${PRELOAD//,/, };"; }

apply_statements() {
  cat <<SQL
ALTER SYSTEM SET pg_stat_statements.track = 'top';
ALTER SYSTEM SET pg_stat_statements.track_utility = off;
ALTER SYSTEM SET pg_stat_statements.save = on;
ALTER SYSTEM SET auto_explain.log_min_duration = '$LOG_MIN_DURATION';
ALTER SYSTEM SET auto_explain.log_analyze = off;
ALTER SYSTEM SET auto_explain.log_buffers = off;
ALTER SYSTEM SET auto_explain.log_format = 'text';
ALTER SYSTEM SET auto_explain.log_nested_statements = off;
ALTER SYSTEM SET compute_query_id = 'on';
SQL
}

revert_statements() {
  cat <<'SQL'
ALTER SYSTEM RESET shared_preload_libraries;
ALTER SYSTEM RESET pg_stat_statements.max;
ALTER SYSTEM RESET pg_stat_statements.track;
ALTER SYSTEM RESET pg_stat_statements.track_utility;
ALTER SYSTEM RESET pg_stat_statements.save;
ALTER SYSTEM RESET auto_explain.log_min_duration;
ALTER SYSTEM RESET auto_explain.log_analyze;
ALTER SYSTEM RESET auto_explain.log_buffers;
ALTER SYSTEM RESET auto_explain.log_format;
ALTER SYSTEM RESET auto_explain.log_nested_statements;
ALTER SYSTEM RESET compute_query_id;
SQL
}

ready() { pg_isready -q -d "$ADMIN_DB" 2>/dev/null; }

wait_ready() { # seconds
  local n=0
  while ! ready; do
    n=$((n + 1))
    [ "$n" -le "$1" ] || return 1
    sleep 1
  done
}

recovery_hint() {
  echo "server did not come back. If the log says a library could not be loaded, remove the" >&2
  echo "shared_preload_libraries line from $PGDATA/postgresql.auto.conf and start it again (launchctl kickstart gui/$(id -u)/$LAUNCHD_JOB)." >&2
}

restart_server() {
  if [ -n "${RESTART_CMD:-}" ]; then
    say "restart: $RESTART_CMD"
    bash -c "$RESTART_CMD"
    wait_ready 60 || { recovery_hint; exit 1; }
    return
  fi
  say "restart: pg_ctl -D $PGDATA stop -m fast -w"
  pg_ctl -D "$PGDATA" stop -m fast -w
  if wait_ready "$RESTART_WAIT"; then
    say "restart: launchd started the server again by itself"
    return
  fi
  say "restart: launchd did not restart it; launchctl kickstart gui/$(id -u)/$LAUNCHD_JOB"
  launchctl kickstart "gui/$(id -u)/$LAUNCHD_JOB" 2>&1 || true
  if wait_ready 20; then return; fi
  say "restart: last resort, pg_ctl start (the server is then not launchd-managed until the next launchd start)"
  pg_ctl -D "$PGDATA" -l "$PG_LOG" -w start
  wait_ready 60 || { recovery_hint; exit 1; }
}

verify() {
  local ok=1 marker
  marker="d4verify$$_$(date +%s)"
  say "verify:"
  local spl; spl=$(q -c 'show shared_preload_libraries')
  case "$spl" in *pg_stat_statements*auto_explain* | *auto_explain*pg_stat_statements*) say "  ok   shared_preload_libraries = $spl" ;;
    *) say "  FAIL shared_preload_libraries = $spl"; ok=0 ;; esac
  q -c 'CREATE EXTENSION IF NOT EXISTS pg_stat_statements' >/dev/null
  local n; n=$(q -c 'select count(*) from pg_stat_statements') || n=ERR
  case "$n" in ERR | "") say "  FAIL select from pg_stat_statements"; ok=0 ;; *) say "  ok   pg_stat_statements answers ($n statements tracked)" ;; esac
  say "  ok   $(q -c "select 'track=' || current_setting('pg_stat_statements.track') || ' max=' || current_setting('pg_stat_statements.max') || ' auto_explain.log_min_duration=' || current_setting('auto_explain.log_min_duration')")"
  # auto_explain end to end: a session sets the threshold to 0, runs a marked statement, and the plan
  # must show up in the server log.
  psql -X -qAt -d "$ADMIN_DB" -c "SET auto_explain.log_min_duration = 0" -c "SELECT 1 /* $marker */, pg_sleep(0.01)" >/dev/null
  sleep 1
  local logtail
  if [ -n "${PG_LOG_CMD:-}" ]; then logtail=$(bash -c "$PG_LOG_CMD" || true); else logtail=$(tail -n 400 "$PG_LOG" 2>/dev/null || true); fi
  if printf '%s' "$logtail" | grep -q "$marker" && printf '%s' "$logtail" | grep -q "Query Text"; then
    say "  ok   auto_explain plan for the marked statement is in the server log (${PG_LOG_CMD:-$PG_LOG})"
  else
    say "  FAIL auto_explain plan not found in ${PG_LOG_CMD:-$PG_LOG}"; ok=0
  fi
  [ "$ok" = 1 ] || { say "VERIFY FAILED"; exit 1; }
  say "VERIFY OK"
}

verify_reverted() {
  say "verify:"
  local spl; spl=$(q -c 'show shared_preload_libraries')
  if [ -z "$spl" ]; then say "  ok   shared_preload_libraries is empty again"; else say "  FAIL shared_preload_libraries = $spl"; exit 1; fi
  say "VERIFY OK"
}

show_current
say
if [ "$revert" = 0 ]; then
  say "Plan to enable (--apply):"
  say "  1. ALTER SYSTEM (writes $PGDATA/postgresql.auto.conf); first the preload line, restart (step 2), then the rest:"
  { apply_preload_statement; apply_statements; [ -z "$STATS_MAX" ] || echo "ALTER SYSTEM SET pg_stat_statements.max = $STATS_MAX;  -- only when STATS_MAX is set; second restart"; } | sed 's/^/       /'
  say "  2. select pg_reload_conf(); then a clean restart (shared_preload_libraries needs it):"
  say "       pg_ctl -D $PGDATA stop -m fast -w, then launchd restarts it (kickstart / pg_ctl start as fallbacks)"
  say "       expected downtime: a few seconds to ~15 s; all client connections are dropped"
  say "  3. CREATE EXTENSION IF NOT EXISTS pg_stat_statements  (in database $ADMIN_DB only; the view shows every database)"
  say "  4. verify: settings, pg_stat_statements answers, an auto_explain plan appears in $PG_LOG"
else
  say "Plan to revert (--revert --apply):"
  say "  1. DROP EXTENSION IF EXISTS pg_stat_statements (database $ADMIN_DB)"
  say "  2. ALTER SYSTEM RESET of everything the enable step set:"
  revert_statements | sed 's/^/       /'
  say "  3. the same clean restart; then verify shared_preload_libraries is empty"
fi
if [ "$apply" = 0 ]; then
  say
  say "Dry run: nothing changed. Add --apply to do it."
  exit 0
fi

say
say "APPLYING"
if [ "$revert" = 0 ]; then
  libdir=$(pg_config --pkglibdir 2>/dev/null || true)
  if [ -n "$libdir" ]; then
    for lib in ${PRELOAD//,/ }; do
      [ -f "$libdir/$lib.so" ] || [ -f "$libdir/$lib.dylib" ] || { echo "$lib is not in $libdir; refusing to restart" >&2; exit 1; }
    done
  fi
  apply_preload_statement | q -f -
  restart_server
  apply_statements | q -f -
  q -c 'select pg_reload_conf()' >/dev/null
  if [ -n "$STATS_MAX" ] && [ "$(q -c 'show pg_stat_statements.max')" != "$STATS_MAX" ]; then
    q -c "ALTER SYSTEM SET pg_stat_statements.max = $STATS_MAX" >/dev/null
    restart_server
  fi
  verify
else
  q -c 'DROP EXTENSION IF EXISTS pg_stat_statements' >/dev/null
  revert_statements | q -f -
  restart_server
  verify_reverted
fi

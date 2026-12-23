#!/usr/bin/env bash
# Top SQL statements of one database, from pg_stat_statements (QA node D4; AU1 uses it).
#
#   scripts/db/top_statements.sh reset  --db NAME
#   scripts/db/top_statements.sh report --db NAME --out DIR [--limit 20] [--min-calls 1]
#
# The server is shared by every worktree's stack and test run, so everything is filtered to ONE
# database (dbid of NAME, the measuring stack's `cadence_dev_<slug>__<slot>`); reset clears only that
# database's rows (pg_stat_statements_reset(0, dbid, 0)). The server needs
# scripts/db/enable_statement_stats.sh applied first.
#
# report writes DIR/top-statements.txt and DIR/top-statements.json: the top statements by total
# time, by calls and by mean time, with normalised SQL (literals are $1, $2, ...), rows, shared
# blocks hit and read, and the window (time of the last reset).
#
# Environment: PGHOST/PGPORT/PGUSER connect as usual. STATS_DB (default postgres) is the database that
# holds the pg_stat_statements extension; it is only the place the view is read from.
set -euo pipefail

STATS_DB="${STATS_DB:-postgres}"
cmd="${1:-}"
shift || true
db="" out="" limit=20 min_calls=1
while [ $# -gt 0 ]; do
  case "$1" in
    --db) db="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --limit) limit="$2"; shift 2 ;;
    --min-calls) min_calls="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
case "$cmd" in reset | report) ;; *) sed -n '2,15p' "$0" >&2; exit 2 ;; esac
[ -n "$db" ] || { echo "--db NAME is required" >&2; exit 2; }
[ "$cmd" = reset ] || [ -n "$out" ] || { echo "report needs --out DIR" >&2; exit 2; }
case "$limit$min_calls" in *[!0-9]*) echo "--limit and --min-calls are integers" >&2; exit 2 ;; esac

# p <sql>: runs the SQL through stdin (psql interpolates :'db', :lim and :minc only there, not with -c).
p() { psql -X -qAt -d "$STATS_DB" -v ON_ERROR_STOP=1 -v db="$db" -v lim="$limit" -v minc="$min_calls" -f - <<<"$1"; }

[ "$(p "select count(*) from pg_database where datname = :'db'")" = 1 ] || { echo "no such database: $db" >&2; exit 1; }
p 'select count(*) from pg_stat_statements limit 1' >/dev/null 2>&1 || {
  echo "pg_stat_statements is not usable in $STATS_DB: run scripts/db/enable_statement_stats.sh --apply (and the extension is created there)" >&2
  exit 1
}

if [ "$cmd" = reset ]; then
  p "select pg_stat_statements_reset(0, (select oid from pg_database where datname = :'db'), 0)" >/dev/null
  echo "reset pg_stat_statements for $db at $(p "select to_char(stats_reset at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS.MS\"Z\"') from pg_stat_statements_info")"
  exit 0
fi

mkdir -p "$out"

# One CTE both outputs use: only this database's rows, whitespace collapsed.
BASE="with b as (
  select s.queryid, s.calls, s.total_exec_time as total_ms, s.mean_exec_time as mean_ms, s.max_exec_time as max_ms,
         s.rows, s.shared_blks_hit as hit, s.shared_blks_read as read,
         case when s.shared_blks_hit + s.shared_blks_read = 0 then null
              else round(100.0 * s.shared_blks_hit / (s.shared_blks_hit + s.shared_blks_read), 1) end as hit_pct,
         regexp_replace(s.query, '\s+', ' ', 'g') as sql
  from pg_stat_statements s
  where s.dbid = (select oid from pg_database where datname = :'db')
    and s.calls >= :minc
    and s.query not like '%pg_stat_statements%')"

JSON_SQL="$BASE
select json_build_object(
  'database', :'db',
  'generated_at', to_char(now() at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"'),
  'window_start', (select to_char(stats_reset at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') from pg_stat_statements_info),
  'evicted_entries_since_reset', (select dealloc from pg_stat_statements_info),
  'distinct_statements', (select count(*) from b),
  'total_calls', (select coalesce(sum(calls), 0) from b),
  'total_time_ms', (select round(coalesce(sum(total_ms), 0)::numeric, 3) from b),
  'by_total_time', (select coalesce(json_agg(t), '[]') from (select queryid::text, calls, round(total_ms::numeric,3) total_ms, round(mean_ms::numeric,3) mean_ms, round(max_ms::numeric,3) max_ms, rows, hit as shared_blks_hit, read as shared_blks_read, hit_pct, sql from b order by total_ms desc limit :lim) t),
  'by_calls', (select coalesce(json_agg(t), '[]') from (select queryid::text, calls, round(total_ms::numeric,3) total_ms, round(mean_ms::numeric,3) mean_ms, round(max_ms::numeric,3) max_ms, rows, hit as shared_blks_hit, read as shared_blks_read, hit_pct, sql from b order by calls desc limit :lim) t),
  'by_mean_time', (select coalesce(json_agg(t), '[]') from (select queryid::text, calls, round(total_ms::numeric,3) total_ms, round(mean_ms::numeric,3) mean_ms, round(max_ms::numeric,3) max_ms, rows, hit as shared_blks_hit, read as shared_blks_read, hit_pct, sql from b order by mean_ms desc limit :lim) t)
)"
p "$JSON_SQL" > "$out/top-statements.json"

section() { # title order-by
  printf '\n== %s (top %s)\n' "$1" "$limit"
  psql -X -q -d "$STATS_DB" -v ON_ERROR_STOP=1 -v db="$db" -v lim="$limit" -v minc="$min_calls" \
    -P pager=off -P format=aligned -f - <<<"$BASE
select calls, round(total_ms::numeric,1) as total_ms, round(mean_ms::numeric,2) as mean_ms, round(max_ms::numeric,1) as max_ms,
       rows, hit as blks_hit, read as blks_read, hit_pct as \"hit%\", left(sql, 150) as sql
from b order by $2 desc limit :lim"
}

{
  p "select 'database: ' || :'db' || E'\nwindow:   ' || to_char(stats_reset at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') || ' to ' || to_char(now() at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') || E'\nevicted:  ' || dealloc || ' entries (non-zero means pg_stat_statements.max is too small)' from pg_stat_statements_info"
  p "$BASE select 'totals:   ' || count(*) || ' distinct statements, ' || coalesce(sum(calls),0) || ' calls, ' || round(coalesce(sum(total_ms),0)::numeric,1) || ' ms' from b"
  echo "(SQL is cut at 150 characters here; the JSON has the full normalised text and the queryid.)"
  section "By total time" total_ms
  section "By calls" calls
  section "By mean time" mean_ms
} > "$out/top-statements.txt"
echo "wrote $out/top-statements.txt and $out/top-statements.json"

#!/usr/bin/env bash
# Runs dev/aged/invariants.sql and prints each violation; exit 1 when any row comes back.
# usage: run_invariants.sh DATABASE MISSION_ID ANCHOR HISTORY_END
set -euo pipefail
db=$1 mission=$2 anchor=$3 history_end=$4
here=$(cd "$(dirname "$0")" && pwd)
out=$(psql -X -h localhost -d "$db" -v ON_ERROR_STOP=1 -v mission="$mission" -v anchor="$anchor" -v history_end="$history_end" \
  -A -t -f "$here/invariants.sql")
if [ -n "$out" ]; then
  echo "$out" | head -50
  echo "invariants: $(echo "$out" | grep -c .) violation row(s)" >&2
  exit 1
fi
echo "invariants: 0 rows on every query ($(grep -c '^SELECT' "$here/invariants.sql") queries)"

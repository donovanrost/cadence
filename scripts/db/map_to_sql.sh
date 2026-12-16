#!/usr/bin/env bash
# Prints the SQL that turns a database migrated by the per-layer tree (schemas platform, management,
# data, control, reads) into the per-area layout of schema_map.tsv and function_map.tsv (ADR-026
# section 7): the area schemas, every table and view moved with SET SCHEMA (owned sequences, indexes,
# constraints and triggers follow), the trigger functions placed beside their tables, the one function
# body that names another area's table qualified, and the emptied layer schemas dropped.
# Usage: map_to_sql.sh > map.sql
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/common.sh"

echo "BEGIN;"
for a in $AREAS; do
  [ "$a" = platform ] || echo "CREATE SCHEMA $a;"
done

# Functions: management's nine go to the area of the tables whose triggers call them.
awk -F'\t' 'NR > 1 && $2 != "platform" { printf "ALTER FUNCTION management.%s() SET SCHEMA %s;\n", $1, $2 }' "$here/function_map.tsv"

# Tables and views (a view moves like a table, with the same statement shape).
awk -F'\t' 'NR > 1 && $4 != $2 { printf "ALTER %s %s.%s SET SCHEMA %s;\n", ($5 == "view" ? "VIEW" : "TABLE"), $4, $1, $2 }' "$here/schema_map.tsv"

cat "$here/function_bodies.sql"
echo "DROP SCHEMA management, data, control, reads;"
echo "COMMIT;"

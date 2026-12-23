#!/bin/sh
# usage: QA_DB=<this stack's database> attribute.sh <name> <path-under-/api/v1/missions/MISSION> ; resets pg_stat_statements of THIS stack's database only,
# makes 5 untimed requests as the administrator, then writes the top statements to $QA_ARTIFACTS/statements/<name>/
set -eu
name=$1; path=$2; db=${QA_DB:?set QA_DB to this stack database, e.g. cadence_dev_<slug>__<slot>}
out=${QA_ARTIFACTS:-$HOME/qa-artifacts/measure}/statements/$name; mkdir -p "$out"
scripts/db/top_statements.sh reset --db $db >/dev/null
python3 - "$path" <<'PY'
import os, sys
sys.path.insert(0, "scripts/qa/measure")
from client import Client
c = Client(os.environ["CADENCE_ADMIN_EMAIL"], os.environ["CADENCE_ADMIN_PASSWORD"], admin_mode=True)
for _ in range(5):
    c.get(f"/api/v1/missions/{os.environ['E2E_MISSION_ID']}{sys.argv[1]}")
PY
scripts/db/top_statements.sh report --db $db --out "$out" --limit 10 >/dev/null

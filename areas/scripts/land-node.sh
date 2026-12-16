#!/usr/bin/env bash
# Land a finished node on areas/integration: merge (ledger conflicts unioned), retire its worktree
# and branch, refresh every project's deps (dev and test), run the gate. Run from the integration
# worktree.   areas/scripts/land-node.sh <ID> [backend|all]
set -uo pipefail
id=${1:?usage: land-node.sh <ID> [backend|all]}; mode=${2:-backend}
here=$(cd "$(dirname "$0")" && pwd -P); root=$(cd "$here/../.." && pwd -P); cd "$root"
lower=$(printf '%s' "$id" | tr '[:upper:]' '[:lower:]'); wt=$HOME/.herdr/worktrees/cadence/areas-$lower
unset CADENCE_ADMIN_EMAIL CADENCE_ADMIN_DISPLAY_NAME CADENCE_ADMIN_PASSWORD
"$here/finish-node.sh" "$id" 2>&1 | tail -1
if git diff --name-only --diff-filter=U | grep -q .; then
  python3 "$here/merge/union_ledgers.py" >/dev/null
  left=$(git diff --name-only --diff-filter=U)
  [ -z "$left" ] || { echo "UNRESOLVED: $left"; exit 3; }
  git commit -q --no-verify --no-edit
  [ -d "$wt" ] && git worktree remove "$wt"
  git branch -d "areas/$id" >/dev/null
fi
git log -1 --format='%h %s'
for p in apps/*/ packages/*/; do
  [ -f "$p/mix.exs" ] || continue
  (cd "$p" && mise exec -- mix deps.get >/dev/null 2>&1 && MIX_ENV=test mise exec -- mix deps.get >/dev/null 2>&1)
done
log=${TMPDIR:-/tmp}/gate-$id.log
GATE_BASE=areas/integration scripts/gate "$mode" > "$log" 2>&1; code=$?
echo "gate $mode exit $code (log $log)"
grep -E ': exit [1-9]|dependency boundaries|Architecture areas' "$log"
exit $code

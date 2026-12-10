#!/usr/bin/env bash
# Merge a finished node and retire its worktree. Run from the integration worktree:
#   cleanup/scripts/finish-node.sh <ID>
# Refuses when the node's worktree is dirty or any process still references it, so a node agent's
# background job is never orphaned. Stops on a merge conflict, leaving the merge open.
set -euo pipefail
id=${1:?usage: finish-node.sh <ID>}
lower=$(printf '%s' "$id" | tr '[:upper:]' '[:lower:]')
wt=$HOME/.herdr/worktrees/cadence/cleanup-$lower
here=$(cd "$(dirname "$0")" && pwd -P)
if [ -d "$wt" ]; then
  dirty=$(git -C "$wt" status --short)
  [ -z "$dirty" ] || { echo "cleanup/$id worktree is dirty:"; echo "$dirty"; exit 1; }
  busy=$(pgrep -f -- "$wt" | grep -vx "$$" || true)
  [ -z "$busy" ] || { echo "processes still reference $wt:"; ps -o pid,etime,command -p $busy | cut -c1-160; exit 1; }
fi
"$here/merge-node.sh" "$id"
git log --oneline -1
if [ -d "$wt" ]; then git worktree remove "$wt"; fi
git branch -d "cleanup/$id" >/dev/null
echo "finished $id"

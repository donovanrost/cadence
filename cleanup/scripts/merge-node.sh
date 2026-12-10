#!/usr/bin/env bash
# Merge a finished node into cleanup/integration. Run from the integration worktree:
#
#   cleanup/scripts/merge-node.sh <ID>
#
# The summary is the node report's title: the first line of cleanup/nodes/<ID>.md,
# "# <ID> <title>", without the "# <ID> " prefix. Merges with --no-ff and stops: it does not run
# the gate, resolve conflicts, push or delete anything.
set -euo pipefail

id=${1:-}
[ -n "$id" ] || { echo "usage: merge-node.sh <ID>" >&2; exit 2; }
root=$(git rev-parse --show-toplevel)
cd "$root"
[ "$(git rev-parse --abbrev-ref HEAD)" = cleanup/integration ] || {
  echo "run this from the cleanup/integration worktree" >&2
  exit 1
}
git rev-parse --verify -q "cleanup/$id" >/dev/null || { echo "no branch cleanup/$id" >&2; exit 1; }

report=$(git show "cleanup/$id:cleanup/nodes/$id.md") || { echo "cleanup/$id has no cleanup/nodes/$id.md" >&2; exit 1; }
title=$(printf '%s\n' "$report" | sed -n '1s/^# *//p')
summary=${title#"$id"}
summary=${summary# }
[ -n "$summary" ] || { echo "the report title has no summary: '$title'" >&2; exit 1; }

git merge --no-ff "cleanup/$id" -m "Merge node $id: $summary"

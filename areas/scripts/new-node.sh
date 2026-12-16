#!/usr/bin/env bash
# Set up the worktree for an areas node. Run it from the orchestrator's worktree (or any worktree
# of this repo):
#
#   areas/scripts/new-node.sh <ID> [--frontend]
#
# Creates branch areas/<ID> from areas/integration in ~/.herdr/worktrees/cadence/areas-<id>,
# trusts mise, fetches deps in every mix project (the workspace root, apps/* and packages/*: each
# has its own deps/ and _build/), writes the dev slot env (`dev/stack env`), and with --frontend
# installs frontend/node_modules. Prints the worktree path on the last line.
#
# deps/ and _build/ are cloned (cp -Rc, APFS clone) from the source worktree's same project only
# when that project has them; a project without them gets `mix deps.get`. Whether the _build clone
# saves compile time is measured in areas/BASELINE.md.
set -euo pipefail

id=${1:-}
frontend=false
[ -n "$id" ] || { echo "usage: new-node.sh <ID> [--frontend]" >&2; exit 2; }
shift
for arg in "$@"; do
  case "$arg" in
    --frontend) frontend=true ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

src=$(cd "$(dirname "$0")/../.." && pwd -P)
lower=$(printf '%s' "$id" | tr '[:upper:]' '[:lower:]')
dest=$HOME/.herdr/worktrees/cadence/areas-$lower
branch=areas/$id
projects=(.)
# Every app and package, including the ones stage 2 extracts, read from the new branch below.
apps_of() { (cd "$1" && ls -d apps/*/ | sed 's:/$::'); }
# Every package, including the ones the plane split adds (L2a-L2d), read from the new branch below.
packages_of() { (cd "$1" && ls -d packages/*/ | sed 's:/$::'); }

git -C "$src" worktree add -b "$branch" "$dest" areas/integration >&2
cd "$dest"
mise trust >&2
projects+=($(apps_of "$dest") $(packages_of "$dest"))

for project in "${projects[@]}"; do
  [ -f "$dest/$project/mix.exs" ] || continue
  for dir in deps _build; do
    if [ -d "$src/$project/$dir" ] && [ -n "$(ls -A "$src/$project/$dir")" ] && [ ! -e "$dest/$project/$dir" ]; then
      cp -Rc "$src/$project/$dir" "$dest/$project/$dir"
    fi
  done
  (cd "$dest/$project" && mise exec -- mix deps.get >&2 && MIX_ENV=test mise exec -- mix deps.get >&2)
done

# `dev/stack env` writes mise.local.toml first, then asks docker for the QuestDB container's
# state; a hung docker daemon blocked it for hours (2026-12-10). Cap it: the env file is all a node needs.
perl -e 'alarm 90; exec @ARGV' dev/stack env >&2 || echo "dev/stack env did not finish (docker?); using the env file it wrote" >&2
[ -f mise.local.toml ] || { echo "dev/stack env wrote no mise.local.toml" >&2; exit 1; }

if $frontend; then
  (cd frontend && mise exec -- corepack pnpm install --frozen-lockfile >&2)
  if [ -L frontend/node_modules ] || [ ! -d frontend/node_modules ]; then
    echo "frontend/node_modules is not a real directory" >&2
    exit 1
  fi
fi

printf '%s\n' "$dest"

#!/usr/bin/env bash
# L2d step 2 of 2: move the files that moves.txt renamed into packages/cadence_flight_types, and
# drop their MAP rows (a package module is not a layer member). Run from the worktree after
# `elixir planes/scripts/move.exs planes/scripts/L2d/moves.txt`.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

pkg=packages/cadence_flight_types
src=apps/cadence/lib/cadence/flight
mkdir -p "$pkg/lib/cadence/flight"

for dir in comms data_sources ground_networks ingress; do
  mkdir -p "$pkg/lib/cadence/flight/$dir"
  for f in "$src/$dir"/*.ex; do
    git mv "$f" "$pkg/lib/cadence/flight/$dir/$(basename "$f")"
  done
done

git rm -q -f "$pkg/lib/.gitkeep"

tmp=$(mktemp)
grep -v -E '	Cadence\.Flight\.' planes/MAP.tsv >"$tmp"
cat "$tmp" >planes/MAP.tsv
rm -f "$tmp"

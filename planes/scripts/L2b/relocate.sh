#!/usr/bin/env bash
# L2b step 2 of 2: move the files that moves.txt renamed into packages/cadence_semantics, and drop
# their MAP rows (a package module is not a layer member). Run from the worktree after
# `elixir planes/scripts/move.exs planes/scripts/L2b/moves.txt`.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

app=apps/cadence
pkg=packages/cadence_semantics
mkdir -p "$pkg/lib/cadence/semantics/derived" "$pkg/test/cadence/semantics" "$pkg/test/support"

git mv "$app/lib/cadence/semantics.ex" "$pkg/lib/cadence/semantics.ex"
for f in "$app"/lib/cadence/semantics/*.ex; do
  git mv "$f" "$pkg/lib/cadence/semantics/$(basename "$f")"
done
for f in "$app"/lib/cadence/semantics/derived/*.ex; do
  git mv "$f" "$pkg/lib/cadence/semantics/derived/$(basename "$f")"
done

git mv "$app/test/cadence/semantics_test.exs" "$pkg/test/cadence/semantics_test.exs"
for f in "$app"/test/cadence/semantics/*_test.exs; do
  git mv "$f" "$pkg/test/cadence/semantics/$(basename "$f")"
done
mkdir -p "$pkg/test/cadence/catalog"
git mv "$app/test/cadence/catalog/xtce_alarm_ranges_test.exs" "$pkg/test/cadence/catalog/xtce_alarm_ranges_test.exs"
git mv "$app/test/support/positional_semantic_algorithm.ex" "$pkg/test/support/positional_semantic_algorithm.ex"

git rm -q -f "$pkg/lib/.gitkeep"

tmp=$(mktemp)
grep -v -E '	Cadence\.(Semantics|Semantics\.[A-Za-z.]+)	' planes/MAP.tsv >"$tmp"
cat "$tmp" >planes/MAP.tsv
rm -f "$tmp"

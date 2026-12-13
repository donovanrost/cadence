#!/usr/bin/env bash
# L2c step 2 of 2: move the files that moves.txt renamed into packages/cadence_capabilities, and
# drop their MAP rows (a package module is not a layer member). Run from the worktree after
# `elixir planes/scripts/move.exs planes/scripts/L2c/moves.txt`.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

pkg=packages/cadence_capabilities
src=apps/cadence/lib/cadence/capability

while IFS= read -r f; do
  rel=${f#"$src"/}
  mkdir -p "$pkg/lib/cadence/capability/$(dirname "$rel")"
  git mv "$f" "$pkg/lib/cadence/capability/$rel"
done < <(git ls-files "$src")

for t in packet_input_definition_test.exs transport_extensions/uplink_gateway/configuration_test.exs; do
  mkdir -p "$pkg/test/cadence/capability/$(dirname "$t")"
  git mv "apps/cadence/test/cadence/capability/$t" "$pkg/test/cadence/capability/$t"
done
# definition_registry_test.exs (needs Capabilities.Registry, data) and dispatch/telemetry_binding_test.exs
# stay in apps/cadence: see L1-design 5.

git rm -q -f "$pkg/lib/.gitkeep"

tmp=$(mktemp)
grep -v -E '	Cadence\.Capability\.' planes/MAP.tsv >"$tmp"
cat "$tmp" >planes/MAP.tsv
rm -f "$tmp"

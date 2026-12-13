#!/usr/bin/env bash
# L2a step 2 of 2: move the files that moves.txt renamed into packages/cadence_boundary, and drop
# their MAP rows (a package module is not a layer member). Run from the worktree after
# `elixir planes/scripts/move.exs planes/scripts/L2a/moves.txt`.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

pkg=packages/cadence_boundary
mkdir -p "$pkg/lib/cadence/boundary" "$pkg/test/cadence/boundary"

for name in ids contract_normalization fingerprint secret_metadata; do
  git mv "apps/cadence/lib/cadence/boundary/$name.ex" "$pkg/lib/cadence/boundary/$name.ex"
done
git mv packages/cadence_catalog/lib/cadence/boundary/content_basis.ex "$pkg/lib/cadence/boundary/content_basis.ex"
git mv apps/cadence/test/cadence/boundary/ids_test.exs "$pkg/test/cadence/boundary/ids_test.exs"
# content_basis_test.exs stays in cadence_catalog: it feeds a Catalog.MissionModel.Reference to
# ContentBasis, and the boundary package has no dependencies. See DEC-L2a-2.

git rm -q -f "$pkg/lib/.gitkeep"

tmp=$(mktemp)
grep -v -E '	Cadence\.Boundary\.(Ids|ContractNormalization|Fingerprint|SecretMetadata)	' planes/MAP.tsv >"$tmp"
cat "$tmp" >planes/MAP.tsv
rm -f "$tmp"

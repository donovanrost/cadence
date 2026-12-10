#!/bin/sh
# [B3b] filesystem -> file_system in both archive trees (lib and test), plus path strings.
set -eu
cd "$(git rev-parse --show-toplevel)"
L=apps/cadence/lib/cadence
T=apps/cadence/test/cadence
for tree in "$L/ingress_archive" "$L/protocol/record_archive"; do
  [ -f "$tree/filesystem.ex" ] && git mv "$tree/filesystem.ex" "$tree/file_system.ex"
  if [ -d "$tree/filesystem" ]; then
    mkdir -p "$tree/file_system"
    for f in $(cd "$tree/filesystem" && find . -type f | sed 's|^\./||'); do
      mkdir -p "$tree/file_system/$(dirname "$f")"
      git mv "$tree/filesystem/$f" "$tree/file_system/$f"
    done
    find "$tree/filesystem" -type d -empty -delete 2>/dev/null || true
  fi
done
for f in "$T"/ingress_archive/filesystem_test.exs "$T"/ingress_archive/filesystem_isolation_test.exs "$T"/protocol/record_archive/filesystem_test.exs; do
  [ -f "$f" ] && git mv "$f" "$(echo "$f" | sed 's|/filesystem|/file_system|')"
done
sed -i '' -e 's|ingress_archive/filesystem\.ex|ingress_archive/file_system.ex|g' \
  -e 's|record_archive/filesystem\.ex|record_archive/file_system.ex|g' \
  -e 's|ingress_archive/filesystem_test|ingress_archive/file_system_test|g' \
  -e 's|record_archive/filesystem_test|record_archive/file_system_test|g' \
  apps/cadence/test/cadence/architecture/dependency_boundary_test.exs \
  docs/how-to/add-an-archive-backend.md docs/apogee/domain/recovery-from-archive.md
if find "$L/ingress_archive" "$L/protocol/record_archive" "$T/ingress_archive" "$T/protocol/record_archive" -name '*filesystem*' | grep -q .; then
  echo "filesystem paths remain" >&2; exit 1
fi

#!/usr/bin/env bash
# Milestone: every project's full suite, one at a time, in the worktree given (default: this one).
#   scripts/qa/milestone_suites.sh [worktree]
# Apps are discovered (apps/* then packages/*), so new area apps are included automatically. Never
# caps failure output: every failure header and each project's Result line and exit code print.
root=${1:-$(cd "$(dirname "$0")/../.." && pwd -P)}
cd "$root" || exit 2
failed=0
for p in apps/*/ packages/*/; do
  p=${p%/}
  [ -f "$p/mix.exs" ] || continue
  echo "===== $p"
  start=$SECONDS
  out=$( (cd "$p" && env -u CADENCE_ADMIN_EMAIL -u CADENCE_ADMIN_DISPLAY_NAME -u CADENCE_ADMIN_PASSWORD mise exec -- env -u OTEL_EXPORTER_OTLP_ENDPOINT MIX_ENV=test mix test 2>&1) ); code=$?
  printf '%s\n' "$out" | grep -E '^\s+[0-9]+\) test |^\s+test/.*exs:[0-9]+|Result|tests?, [0-9]+ failures?|Finished in'
  echo "===== $p exit $code ($((SECONDS-start))s)"
  [ $code -eq 0 ] || failed=1
done
exit $failed

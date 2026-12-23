#!/bin/sh
# The crawl (D2a, D2b): route table from the real router, parameters filled over REST, every route
# visited per persona (cold load, warm hops, sweep, interactions), judged against docs/qa/targets.json and
# reported under var/qa/crawl/. Run from frontend/apps/console under `mise exec --` against a stack
# that is up (dev/stack up --measure --profile=reference for the reference conditions); pnpm test:crawl
# calls this.
#
#   CRAWL_MODE=sweep|timing        sweep (default): indicative, CRAWL_WORKERS workers (default: the e2e
#                                  default, 3). timing: 1 worker, the quiet-machine check, and 3 cold loads
#                                  for the ops class (DEC-D1-1): the AU2 numbers
#   CRAWL_ONLY=ops.now,ops.fleet   visit ids or route-name prefixes, comma list (default all)
#   CRAWL_PERSONAS=orgAdmin,...    default all four
#   CRAWL_WARM_LOADS / CRAWL_COLD_LOADS / CRAWL_COLD_CLASSES   the statistic (see config.ts)
#   CRAWL_VIEWPORT=phone           390x844
#   CRAWL_OUT, CRAWL_RAW           where the report and the raw per-visit files go
#   CRAWL_ALLOW_BUSY=1             run a timing crawl on a busy machine (the report says so)
#   CRAWL_IN_CONTACT=1             crawl a craft that is streaming telemetry (QA-12501): books a fresh
#                                  300 s pass over REST (dev/seed/earendil_streaming_pass.exs), waits for
#                                  the craft's first alarm, crawls that craft (use with CRAWL_ONLY=ops.spacecraft)
#                                  and fails when the pass ended before the visits did. Not the default.
#
#   run.sh --confirm <report.json> re-runs only that report's offenders with 20 loads each
set -eu
cd "$(dirname "$0")/../.."
PW=../../node_modules/.bin/playwright

confirm=""
if [ "${1:-}" = "--confirm" ]; then
  confirm="${2:?usage: run.sh --confirm <report.json>}"
fi

if [ -z "${CRAWL_WORKERS:-}" ]; then
  if [ "${CRAWL_MODE:-sweep}" = timing ]; then CRAWL_WORKERS=1; else CRAWL_WORKERS=3; fi
fi

mkdir -p e2e/.crawl test-results/crawl/visits
rm -f test-results/crawl/visits/*.json test-results/crawl/never-ready.log

echo "[crawl] 0/4 preflight"
node e2e/crawl/preflight.ts

if [ "${CRAWL_IN_CONTACT:-0}" = 1 ]; then
  echo "[crawl] 0b/4 book a telemetry pass and wait for its first alarm (CRAWL_IN_CONTACT)"
  rm -f e2e/.crawl/in-contact.json
  MIX_INSTALL_DIR="${MIX_INSTALL_DIR:-$PWD/../../../var/stack/mix-install}" \
    elixir ../../../dev/seed/earendil_streaming_pass.exs "$PWD/e2e/.crawl/in-contact.json"
fi

echo "[crawl] 1/4 route table from the real router (DEV off)"
CRAWL_DUMP_ROUTES="$PWD/e2e/.crawl/routes.json" \
  ../../node_modules/.bin/vp test --run e2e/support/crawl-routes.test.ts

echo "[crawl] 2/4 setup sessions, fill parameters, write the inventory"
$PW test --project=crawl-prepare

if [ -n "$confirm" ]; then
  export CRAWL_CONFIRM=1 CRAWL_WARM_LOADS=20 CRAWL_COLD_LOADS=20 CRAWL_COLD_CLASSES=
  CRAWL_PAIRS=$(node e2e/crawl/confirm.ts list "$confirm")
  if [ -z "$CRAWL_PAIRS" ]; then echo "[crawl] $confirm has no offenders"; exit 0; fi
  export CRAWL_PAIRS
  echo "[crawl] 3/4 confirming: $CRAWL_PAIRS"
  status=0
  $PW test --project=crawl --no-deps --max-failures=0 --workers="$CRAWL_WORKERS" || status=$?
  node e2e/crawl/confirm.ts result "$confirm"
  exit "$status"
fi

echo "[crawl] 3/4 visit every route per persona (workers $CRAWL_WORKERS, mode ${CRAWL_MODE:-sweep})"
started=$(date +%s)
status=0
$PW test --project=crawl --no-deps --max-failures=0 --workers="$CRAWL_WORKERS" || status=$?
wall=$(( $(date +%s) - started ))
if [ "${CRAWL_IN_CONTACT:-0}" = 1 ]; then
  node e2e/crawl/in-contact.ts check "$PWD/e2e/.crawl/in-contact.json" || status=1
fi

echo "[crawl] 4/4 merge the per-visit records (visit wall ${wall} s)"
node e2e/crawl/merge.ts "$wall" "$CRAWL_WORKERS"
exit "$status"

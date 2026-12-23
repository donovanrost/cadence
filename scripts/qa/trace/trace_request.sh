#!/usr/bin/env bash
# usage: trace_request.sh <api path> <seconds> <match>  (run from the worktree, under mise exec)
set -euo pipefail
cd "$(dirname "$0")/../../.."
HN=$(hostname -s); SLOT=${CADENCE_DEV_SLOT:?}
# Erlang distribution must resolve this host to loopback (a Tailscale name breaks Node.connect to dev stacks).
if [ -z "${ERL_INETRC:-}" ]; then
  ERL_INETRC=$(mktemp -t inetrc.XXXXXX)
  printf '{host, {127,0,0,1}, ["%s"]}.\n{lookup, [file, native]}.\n' "$HN" > "$ERL_INETRC"
fi
export ERL_INETRC
elixir --sname "probe_$$" --cookie "$CADENCE_ERLANG_COOKIE" scripts/qa/trace/sample_stacks.exs "cadence_${SLOT}@${HN}" "$2" "$3" &
sleep 4
(cd scripts/qa/measure && python3 -c "
import os,sys
from client import *
c=Client('qa-org-admin@example.com', os.environ['E2E_PERSONA_PASSWORD'])
s,b,h,ms=c.get('/api/v1/missions/'+os.environ['E2E_MISSION_ID']+'$1'); print(s,round(ms))")
wait

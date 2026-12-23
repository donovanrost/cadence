#!/bin/sh
# usage: scripts/qa/measure/run_sweeps.sh <condition-label> <routes-file> <profile> [admin]
# Three sweeps (3 warm-ups discarded, n=30 each; n=10 per sweep when a route's warm-up median is over 1 s, so 30 pooled)
# of the routes file, each into $QA_ARTIFACTS/<label>-s1..s3, with the load before and after each sweep.
# Run from the repo root under: env -u OTEL_EXPORTER_OTLP_ENDPOINT mise exec -- ...
set -eu
ART=${QA_ARTIFACTS:-$HOME/qa-artifacts/measure}
label=$1; routes=$2; profile=$3; user=${4:-}
mkdir -p "$ART/$label"
for i in 1 2 3; do
  uptime >> "$ART/$label/load.txt"
  AU1_USER=$user python3 scripts/qa/measure/time_sweep.py --label "$label-s$i" --routes "$routes" --profile "$profile" \
    > "$ART/$label/sweep$i.log" 2>&1
  uptime >> "$ART/$label/load.txt"
done

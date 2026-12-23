#!/bin/sh
# usage: quiet_wait.sh <database> <out-file>   load1 < 4 and 0 other active backends on <database>, held 2 min, bounded 45 min.
# Samples every 5 s (a sample over the line restarts the 2 minute hold). Exit 0 quiet, 1 bound reached (lowest load1 seen is printed).
db=$1; out=$2; start=$(date +%s); held=0; low=999
: > "$out"
while [ $(( $(date +%s) - start )) -lt 2700 ]; do
  l=$(uptime | sed 's/.*load averages*: *//' | awk '{gsub(",","",$1); print $1}')
  b=$(psql -X -h localhost -d postgres -Atc "select count(*) from pg_stat_activity where datname='$db' and state='active' and pid<>pg_backend_pid()")
  low=$(echo "$l $low" | awk '{print ($1<$2)?$1:$2}')
  ok=$(echo "$l $b" | awk '{print ($1<4 && $2==0)?1:0}')
  echo "$(date -u +%H:%M:%SZ) load1=$l active_backends=$b ok=$ok held=$held" >> "$out"
  if [ "$ok" = 1 ]; then held=$((held+5)); else held=0; fi
  [ "$held" -ge 120 ] && { echo "quiet: held 120 s"; exit 0; }
  sleep 5
done
echo "bound reached; lowest load1 $low"; exit 1

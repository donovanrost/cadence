#!/usr/bin/env bash
# Compile apps/cadence, cadence_web and the simulator in test env and delete every alias line the
# compiler reports as unused. Repeat until none are left (max 4 passes).
root=$1
for pass in 1 2 3 4; do
  out=$(cd "$root" && env -u CADENCE_ADMIN_EMAIL -u CADENCE_ADMIN_DISPLAY_NAME -u CADENCE_ADMIN_PASSWORD mise exec -- env MIX_ENV=test mix workspace.run -t compile -p cadence -p cadence_web -p cadence_simulator --order postorder -- --force 2>&1)
  locs=$(printf '%s\n' "$out" | grep -A6 'warning: unused alias' | grep -oE '└─ (\([a-z_ 0-9.]+\) )?[a-z_/.]+\.exs?:[0-9]+' | sed -E 's/└─ (\([a-z_ 0-9.]+\) )?//' | sort -u)
  [ -z "$locs" ] && { echo "pass $pass: no unused aliases"; exit 0; }
  echo "pass $pass: $(printf '%s\n' "$locs" | wc -l | tr -d ' ') unused"
  printf '%s\n' "$locs" | python3 -c '
import sys,os,glob
root=sys.argv[1]
locs=sorted((l.rsplit(":",1)[0], int(l.rsplit(":",1)[1])) for l in sys.stdin.read().split())
for f,ln in sorted(locs, key=lambda x:(x[0],-x[1])):
    loc=f"{f}:{ln}"
    cands=[os.path.join(root,"apps",a,f) for a in ("cadence","cadence_web","cadence_simulator")]
    p=next((c for c in cands if os.path.exists(c)),None)
    if not p: print("missing",loc); continue
    L=open(p).read().split("\n")
    if L[ln-1].lstrip().startswith("alias "): del L[ln-1]; open(p,"w").write("\n".join(L))
    else: print("not alias line",loc)
' "$root"
done

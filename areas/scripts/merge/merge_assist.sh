#!/usr/bin/env bash
# Usage: merge_assist.sh <head-side manifests, comma-separated> <merge-side manifests, comma-separated>
# Run in the integration worktree with an open merge. Stops if a non-alias code hunk exists.
set -u
S=$(cd "$(dirname "$0")" && pwd)
H=$1; M=$2
na=0
for f in $(git diff --name-only --diff-filter=U | grep -v '^areas/'); do
  r=$(python3 - "$f" <<'PY'
import re,sys
f=sys.argv[1]; s=open(f).read()
hunks=re.findall(r'<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n', s, flags=re.S)
na=[h for h in hunks if any(l.strip() and not l.strip().startswith(('alias ','#','defmodule ','as:','@behaviour','import ')) and not re.match(r'^[A-Z][\w.]*[,}]?$',l.strip()) for l in (h[0]+h[1]).splitlines())]
print(len(na))
for o,t in na[:2]:
    print("  OURS:", o.strip()[:200].replace('\n',' | ')); print("  THEIRS:", t.strip()[:200].replace('\n',' | '))
PY
)
  n=$(printf '%s\n' "$r" | head -1)
  if [ "$n" != "0" ]; then echo "NON-ALIAS HUNKS in $f:"; printf '%s\n' "$r" | tail -n +2; na=1; fi
done
[ $na = 1 ] && { echo "stop: resolve non-alias hunks by hand, then rerun"; exit 2; }
for f in $(git diff --name-only --diff-filter=U | grep -v '^areas/'); do
  python3 - "$f" <<'PY'
import re,sys
f=sys.argv[1]; s=open(f).read()
s=re.sub(r'<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n', lambda m: m.group(2), s, flags=re.S)
open(f,'w').write(s)
PY
done
git add -A apps dev docs areas config scripts 2>/dev/null
left=$(git diff --name-only --diff-filter=U); [ -n "$left" ] && { echo "still unmerged: $left"; exit 3; }
IFS=, read -ra HM <<< "$H"
for m in "${HM[@]}"; do [ -f "$m" ] && echo "replay $m: $(mise exec -- elixir scripts/refactor/move.exs "$m" 2>&1 | grep -E 'files rewritten' | tr -s ' ')"; done
git add -A apps dev docs areas config scripts 2>/dev/null
python3 "$S/alias_scan.py" "$H" "$M" --apply | tail -12
git add -A apps dev
"$S/drop_unused_aliases.sh" "$PWD"
git diff --cached --name-only HEAD | grep -E '\.exs?$' | while read f; do [ -f "$f" ] && echo "$f"; done | xargs python3 "$S/alias_sort.py"
git add -A apps dev
echo "merge_assist done"

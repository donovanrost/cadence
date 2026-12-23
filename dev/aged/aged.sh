# shellcheck shell=bash
# The aged mission commands of dev/stack (sourced by it, which provides $root $state $db $container
# $slot $qhttp $server_port and the helpers start_process, stop_process, wait_http, run_mix, set_env).
#   dev/stack aged build [--days D]      seed is up; ages it, writes D days of history, projects, checks
#   dev/stack aged snapshot              Postgres template database + APFS clone of var/questdb
#   dev/stack aged restore [--from DIR]  puts a snapshot into this slot (default: this worktree's)
#   dev/stack aged status|drop
aged_home=$root/var/aged

aged_days() {
  local days
  days=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["days"])' "$root/dev/aged/profile.json")
  while [ "$#" -gt 0 ]; do
    case "$1" in --days) days=$2; shift ;; esac
    shift
  done
  echo "$days"
}

# A snapshot is valid for one recipe: the profile, the recipe's source, the SQL it runs and the
# schema baselines. Any change gives another key.
aged_digest() {
  (cd "$root" && cat dev/aged/profile.json dev/aged/*.exs dev/aged/*.sql dev/aged/*.sh \
    $(git ls-files 'packages/cadence_history/lib' 'apps/*/priv/repo/*/baseline.sql') | shasum -a 256 | cut -c1-12)
}

aged_key() { echo "$1-$2-$(aged_digest)"; }
aged_template_db() { echo "cadence_aged_$(echo "$1" | tr '-' '_')"; }

aged_psql() { psql -X -h localhost -d "${1:-$db}" "${@:2}"; }

aged_free_gib() { df -k /System/Volumes/Data | awk 'END {print int($4 / 1048576)}'; }

aged_build() {
  local days count started step
  days=$(aged_days "$@")
  [ -f "$state/seed.ids" ] || { echo "no $state/seed.ids: run dev/stack up --measure --profile=reference first" >&2; exit 1; }
  if [ "$(aged_free_gib)" -lt 30 ]; then echo "aged build: less than 30 GiB free on the data volume" >&2; exit 1; fi
  count=$(psql -X -h localhost -d "$db" -Atc "select count(*) from fleet.mission_source_endpoints where mission_id='$(sed -n 2p "$state/seed.ids")'")
  mkdir -p "$aged_home"
  started=$(date +%s)
  step() { printf '[aged %s s] %s\n' "$(( $(date +%s) - started ))" "$1"; }

  if ! running phoenix; then
    start_process phoenix "$root" mise run cadence
    wait_http "http://127.0.0.1:$server_port/health/ready" phoenix
  fi
  step "context"
  (cd "$root" && MIX_INSTALL_DIR="$state/mix-install" mise exec -- elixir dev/aged/context.exs "$aged_home/context.json")
  step "stop phoenix, clean any earlier history, truncate QuestDB"
  stop_process phoenix
  aged_psql "$db" -v ON_ERROR_STOP=1 -q -f "$root/dev/aged/clean_history.sql"
  curl -sf -G "http://127.0.0.1:$qhttp/exec" --data-urlencode "query=truncate table telemetry_observations" >/dev/null || true
  step "age the seed by $days days"
  local already=0 delta
  # How far the seed is already aged is read from the data (the age of its oldest spacecraft), not
  # from a marker file: a `dev/stack reset` makes a new seed and a marker left from the old one
  # skipped the shift (BUG-MS2-5).
  already=$(psql -X -h localhost -d "$db" -Atc "select coalesce(current_date - min(inserted_at)::date, 0) from fleet.mission_spacecraft")
  delta=$(( days - already ))
  if [ "$delta" -gt 0 ]; then
    aged_psql "$db" -v ON_ERROR_STOP=1 -q -v days="$delta" -f "$root/dev/aged/shift_seed.sql"
  fi
  step "generate, write observations, COPY"
  (cd "$root/apps/cadence_web" && AGED_DAYS=$days AGED_CONTEXT="$aged_home/context.json" AGED_OUT="$aged_home/work" \
    mise exec -- mix run --no-start ../../dev/aged/build.exs) 2>&1 | tee "$aged_home/build.log"
  step "project mission events (the product's rebuild)"
  (cd "$root/apps/cadence_web" && mise exec -- mix run --no-start ../../dev/aged/project.exs "$(sed -n 2p "$state/seed.ids")") 2>&1 | tail -3
  step "start phoenix"
  start_process phoenix "$root" mise run cadence
  wait_http "http://127.0.0.1:$server_port/health/ready" phoenix
  step "invariants"
  local manifest=$aged_home/work/build-manifest.json
  "$root/dev/aged/run_invariants.sh" "$db" "$(sed -n 2p "$state/seed.ids")" \
    "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["anchor"])' "$manifest")" \
    "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["history_end"])' "$manifest")"
  python3 "$root/dev/aged/invariants_questdb.py" "$db" "http://127.0.0.1:$qhttp" "$(sed -n 2p "$state/seed.ids")" \
    "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["anchor"])' "$manifest")" \
    "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["history_end"])' "$manifest")"
  step "REST smoke and the attention the history leaves open"
  (cd "$root" && MIX_INSTALL_DIR="$state/mix-install" mise exec -- elixir dev/aged/smoke.exs --json "$aged_home/work/smoke.json")
  (cd "$root" && MIX_INSTALL_DIR="$state/mix-install" mise exec -- elixir dev/aged/attention.exs | tail -1 > "$aged_home/work/attention.json")
  step "done ($count spacecraft, $days days)"
}

aged_snapshot() {
  local days count key template dest
  [ -f "$aged_home/work/build-manifest.json" ] || { echo "no build to snapshot" >&2; exit 1; }
  days=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["days"])' "$aged_home/work/build-manifest.json")
  count=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["spacecraft"])' "$aged_home/work/build-manifest.json")
  key=$(aged_key "$count" "$days")
  template=$(aged_template_db "$key")
  dest=$aged_home/$key
  stop_process phoenix
  stop_process simulator
  # The manifest must describe the state the clone is taken from (BUG-CPB-1): recount it now, with the app
  # stopped and no other backend connected; it fails rather than write a stale one.
  python3 "$root/dev/aged/recount_manifest.py" "$aged_home/work/build-manifest.json" "$db" "http://127.0.0.1:$qhttp"
  docker stop "$container" >/dev/null
  psql -X -h localhost -d postgres -q -c "select pg_terminate_backend(pid) from pg_stat_activity where datname='$db' and pid <> pg_backend_pid()" >/dev/null
  dropdb -h localhost --if-exists "$template"
  local t0; t0=$(date +%s)
  createdb -h localhost -T "$db" "$template"
  rm -rf "$dest"; mkdir -p "$dest"
  cp -c -R "$root/var/questdb" "$dest/questdb"
  cp -R "$root/var/reflect_orbital" "$dest/reflect_orbital" 2>/dev/null || true
  cp "$state/seed.ids" "$dest/seed.ids"
  cp "$aged_home/context.json" "$aged_home/work/build-manifest.json" "$aged_home/build.log" "$dest/"
  cp "$aged_home/work/smoke.json" "$aged_home/work/attention.json" "$dest/" 2>/dev/null || true
  python3 - "$dest" "$template" "$key" "$(git -C "$root" rev-parse HEAD)" <<'PY'
import json, sys, datetime
dest, template, key, commit = sys.argv[1:]
m = json.load(open(dest + "/build-manifest.json"))
m.update({"key": key, "template_database": template, "commit": commit, "snapshot_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")})
json.dump(m, open(dest + "/manifest.json", "w"), indent=2)
PY
  docker start "$container" >/dev/null
  wait_http "http://127.0.0.1:$qhttp/exec?query=select%201" questdb
  printf 'snapshot %s: postgres template %s, questdb clone %s (%s s)\n' "$key" "$template" "$dest/questdb" "$(( $(date +%s) - t0 ))"
}

aged_restore() {
  local from="" key
  while [ "$#" -gt 0 ]; do
    case "$1" in --from) from=$2; shift ;; esac
    shift
  done
  if [ -z "$from" ]; then
    from=$(ls -dt "$aged_home"/*-*-* 2>/dev/null | head -1 || true)
  fi
  [ -n "$from" ] && [ -f "$from/manifest.json" ] || { echo "no snapshot (use --from <dir with manifest.json>)" >&2; exit 1; }
  local template anchor today t0
  template=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["template_database"])' "$from/manifest.json")
  anchor=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["history_end"][:10])' "$from/manifest.json")
  today=$(date -u +%Y-%m-%d)
  if [ "$anchor" != "$today" ]; then
    echo "warning: snapshot history ends on $anchor (UTC), today is $today: windows such as 'last 24 hours' are shifted; rebuild for a timed run" >&2
  fi
  t0=$(date +%s)
  stop_process phoenix
  stop_process simulator
  docker stop "$container" >/dev/null 2>&1 || true
  psql -X -h localhost -d postgres -q -c "select pg_terminate_backend(pid) from pg_stat_activity where datname='$db' and pid <> pg_backend_pid()" >/dev/null
  dropdb -h localhost --if-exists "$db"
  createdb -h localhost -T "$template" "$db"
  rm -rf "$root/var/questdb" "$root/var/reflect_orbital"
  cp -c -R "$from/questdb" "$root/var/questdb"
  [ -d "$from/reflect_orbital" ] && cp -R "$from/reflect_orbital" "$root/var/reflect_orbital"
  cp "$from/seed.ids" "$state/seed.ids"
  set_env E2E_ORG_ID "$(sed -n '1p' "$state/seed.ids")"
  set_env E2E_MISSION_ID "$(sed -n '2p' "$state/seed.ids")"
  if docker inspect "$container" >/dev/null 2>&1; then docker rm "$container" >/dev/null; fi
  questdb_up
  run_mix cadence.db.migrate
  # The counts are the restore's alone only until the product boots (it then writes rows of its
  # own, BUG-AU2-10), so they are checked here, exactly, and a difference stops the restore before
  # the marker below is written.
  python3 "$root/dev/aged/verify_counts.py" "$from/manifest.json" "$db" "http://127.0.0.1:$qhttp"
  # The snapshot keeps the password hashes of the slot that built it: give the personas this slot's.
  (cd "$root/apps/cadence_web" && mise exec -- mix run --no-start ../../dev/aged/personas.exs)
  start_process simulator "$root/apps/cadence_simulator" mix run --no-start --no-halt ../../dev/reflect_orbital_simulator.exs
  wait_http "http://127.0.0.1:$sim_port" simulator
  start_process phoenix "$root" mise run cadence
  wait_http "http://127.0.0.1:$server_port/health/ready" phoenix
  (cd "$root" && SEED_IDS="$state/seed.ids" PORT="$server_port" MIX_INSTALL_DIR="$state/mix-install" mise exec -- elixir dev/aged/reinvite.exs)
  python3 - "$state/measure.json" "$from/manifest.json" <<'PY'
import json, sys
try:
    m = json.load(open(sys.argv[1]))
except OSError:
    m = {}
a = json.load(open(sys.argv[2]))
m["history"] = "aged-%sd" % a["days"]
m["aged"] = {k: a[k] for k in ("key", "days", "spacecraft", "profile_digest", "anchor", "history_end")}
json.dump(m, open(sys.argv[1], "w"), indent=2)
PY
  printf 'restored %s into slot %s (%s s)\n' "$(basename "$from")" "$slot" "$(( $(date +%s) - t0 ))"
}

aged_status() {
  local latest
  latest=$(ls -dt "$aged_home"/*-*-* 2>/dev/null | head -1 || true)
  if [ -z "$latest" ]; then echo "aged: no snapshot in $aged_home"; return; fi
  python3 - "$latest/manifest.json" "$(aged_digest)" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
print("aged snapshot", m["key"], "anchor", m["anchor"], "history_end", m["history_end"])
print("recipe digest matches the working tree:", m["key"].endswith(sys.argv[2]))
for t, n in sorted(m["postgres_rows"].items()):
    print("  %-48s %10d" % (t, n))
print("  %-48s %10d" % ("questdb telemetry_observations", m["observations_written"]))
PY
}

aged_drop() {
  local dir t
  for dir in "$aged_home"/*-*-*; do
    [ -d "$dir" ] || continue
    t=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["template_database"])' "$dir/manifest.json" 2>/dev/null || true)
    [ -n "$t" ] && dropdb -h localhost --if-exists "$t"
    rm -rf "$dir"
  done
  echo "aged snapshots dropped"
}

# `dev/stack up --measure --aged[=DAYS]`: restore the snapshot of the current recipe when there is one
# (and it is of today), else seed, build and snapshot. The stack is up (Phoenix, simulator, QuestDB).
aged_up() {
  local days count key dir
  days=$(aged_days ${aged_days_arg:+--days "$aged_days_arg"})
  count=${EARENDIL_SPACECRAFT_COUNT:-$(sed -n '1p' "$measure_file")}
  key=$(aged_key "$count" "$days")
  dir=$aged_home/$key
  if [ -f "$dir/manifest.json" ] && [ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["history_end"][:10])' "$dir/manifest.json")" = "$(date -u +%Y-%m-%d)" ]; then
    echo "aged: restoring snapshot $key"
    aged_restore --from "$dir"
  else
    echo "aged: no snapshot of today for $key: seed, build, snapshot"
    rm -f "$aged_home/seed-aged-by"
    EARENDIL_PLANNING_SPACECRAFT=${EARENDIL_PLANNING_SPACECRAFT:-$count} "$0" seed-rest
    aged_build --days "$days"
    aged_snapshot
    aged_restore --from "$dir"
  fi
}

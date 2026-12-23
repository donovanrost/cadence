#!/usr/bin/env python3
"""Rewrites a build manifest's row counts from the live databases, for the state a snapshot is cloned from.
usage: recount_manifest.py MANIFEST DATABASE QUESTDB_HTTP   (exit 1 if a backend other than this one is connected)

aged_snapshot runs it after Phoenix and the simulator are stopped, so the manifest describes exactly the state
the clone is taken from (BUG-CPB-1: the manifest counted at COPY time, the app started afterwards and wrote rows,
and the restore's exact check failed). It fails loudly if it cannot get quiescence: a stale manifest is never
written. The restore's comparison stays exact."""
import json, subprocess, sys, time

import verify_counts


def other_backends(db):
    out = subprocess.run(["psql", "-X", "-h", "localhost", "-d", "postgres", "-Atc",
                          "select count(*) from pg_stat_activity where datname = '%s' and pid <> pg_backend_pid()" % db],
                         capture_output=True, text=True, check=True).stdout.strip()
    return int(out)


def wait_quiescent(db, seconds=60):
    deadline = time.time() + seconds
    while True:
        n = other_backends(db)
        if n == 0:
            return
        if time.time() > deadline:
            sys.exit(f"recount_manifest: {n} backend(s) still connected to {db} after {seconds} s; not writing a manifest")
        time.sleep(2)


def main(path, db, qdb):
    wait_quiescent(db)
    m = json.load(open(path))
    before = dict(m["postgres_rows"]), m["observations_written"]
    m["postgres_rows"] = {t: verify_counts.postgres_count(db, t) for t in m["postgres_rows"]}
    m["observations_written"] = verify_counts.questdb_count(qdb)
    if other_backends(db) != 0:
        sys.exit(f"recount_manifest: a backend connected to {db} while counting; not writing a manifest")
    for t, n in sorted(m["postgres_rows"].items()):
        if n != before[0][t]:
            print(f"recount: {t} {before[0][t]} -> {n}")
    if m["observations_written"] != before[1]:
        print(f"recount: observations {before[1]} -> {m['observations_written']}")
    json.dump(m, open(path, "w"), indent=2)
    print("manifest recounted from the quiescent state")


if __name__ == "__main__":
    main(*sys.argv[1:4])

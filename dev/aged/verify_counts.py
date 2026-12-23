#!/usr/bin/env python3
"""Row counts of a snapshot's manifest against the live databases.
usage: verify_counts.py MANIFEST DATABASE QUESTDB_HTTP   (exit 1 on a difference)

Run it on a restored snapshot BEFORE the product boots (aged_restore does): then the counts are the
restore's alone, and any difference is a broken restore. After boot the running product legitimately
writes rows (BUG-AU2-10: one commanding.command_group_events row), so a post-boot check can't tell
drift from damage. `differences` is the comparison, pure, and tested in test_verify_counts.py."""
import json, subprocess, sys, urllib.parse, urllib.request


def differences(manifest, postgres_counts, observations):
    """Exact comparison: a list of (name, expected, actual) for every count that is not equal.
    A table the manifest lists but the database lacks counts as a difference (actual None); a table
    the database has beyond the manifest is not this check's business."""
    out = []
    for table, expected in sorted(manifest["postgres_rows"].items()):
        actual = postgres_counts.get(table)
        if actual != expected:
            out.append((table, expected, actual))
    if observations != manifest["observations_written"]:
        out.append(("questdb telemetry_observations", manifest["observations_written"], observations))
    return out


def postgres_count(db, table):
    out = subprocess.run(["psql", "-X", "-h", "localhost", "-d", db, "-Atc", f"select count(*) from {table}"],
                         capture_output=True, text=True, check=True).stdout.strip()
    return int(out)


def questdb_count(qdb):
    q = urllib.parse.urlencode({"query": "select count() from telemetry_observations"})
    with urllib.request.urlopen(qdb.rstrip("/") + "/exec?" + q, timeout=120) as r:
        return json.load(r)["dataset"][0][0]


def main(manifest_path, db, qdb):
    m = json.load(open(manifest_path))
    counts = {t: postgres_count(db, t) for t in m["postgres_rows"]}
    n = questdb_count(qdb)
    bad = {name for name, _, _ in differences(m, counts, n)}
    rows = [(t, e, counts[t]) for t, e in sorted(m["postgres_rows"].items())]
    rows.append(("questdb telemetry_observations", m["observations_written"], n))
    for name, expected, actual in rows:
        print(f"{name:48} manifest {expected:>9} now {actual:>9}{'  <-- DIFFERS' if name in bad else ''}")
    print("counts match the manifest" if not bad else f"{len(bad)} count(s) differ")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:4]))

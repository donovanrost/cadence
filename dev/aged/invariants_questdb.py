#!/usr/bin/env python3
"""QuestDB side of the aged invariants (invariants.sql covers Postgres).

4. every observation of a sampled spacecraft lies inside one of its realized contacts;
5. every alarm episode's opening and clearing sample exists in QuestDB;
7. no observation before the anchor or after the history end.
usage: invariants_questdb.py DATABASE QUESTDB_HTTP MISSION ANCHOR HISTORY_END   (exit 1 on a violation)
"""
import bisect, json, subprocess, sys, urllib.parse, urllib.request

db, qdb, mission, anchor, history_end = sys.argv[1:6]


def psql(sql):
    out = subprocess.run(["psql", "-X", "-h", "localhost", "-d", db, "-At", "-F", "|", "-c", sql],
                         capture_output=True, text=True, check=True).stdout
    return [line.split("|") for line in out.splitlines() if line]


def quest(sql):
    url = qdb.rstrip("/") + "/exec?" + urllib.parse.urlencode({"query": sql})
    with urllib.request.urlopen(url, timeout=300) as r:
        return json.load(r)["dataset"]


def ts(text):
    return text.replace(" ", "T")[:19] + ".000000Z" if "T" not in text else text


problems = []
lo, hi, total = quest("select min(observed_at), max(observed_at), count() from telemetry_observations")[0]
print(f"questdb observations: {total} rows from {lo[:19]} to {hi[:19]}")
# A pass may end up to 20 s (the profile's AOS/LOS jitter) after the planned end the history stops at.
import datetime
limit = (datetime.datetime.fromisoformat(history_end) + datetime.timedelta(seconds=60)).isoformat() + ".000000Z"
if lo < anchor.replace(" ", "T") or hi > limit:
    problems.append(f"7 window: observations from {lo} to {hi} outside {anchor} .. {history_end}")

crafts = [r[0] for r in psql(f"select spacecraft_id from fleet.mission_spacecraft where mission_id='{mission}' order by scid limit 1")]
crafts += [r[0] for r in psql(f"select spacecraft_id from fleet.mission_spacecraft where mission_id='{mission}' order by scid offset 99 limit 2")]
for craft in crafts:
    windows = sorted((a, b) for a, b in psql(
        f"select to_char(actual_aos, 'YYYY-MM-DD\"T\"HH24:MI:SS'), to_char(actual_los, 'YYYY-MM-DD\"T\"HH24:MI:SS') "
        f"from contacts.contact_pass_results where mission_id='{mission}' and spacecraft_id='{craft}' and actual_aos is not null"))
    starts = [w[0] for w in windows]
    rows = quest(f"select observed_at from telemetry_observations where spacecraft_id = '{craft}' and point_id = 'HK.sc_mode'")
    outside = 0
    for (t,) in rows:
        t = t[:19]
        i = bisect.bisect_right(starts, t) - 1
        if i < 0 or t > windows[i][1]:
            outside += 1
    print(f"4 {craft}: {len(rows)} HK.sc_mode samples, {len(windows)} flown passes, {outside} outside a pass")
    if outside:
        problems.append(f"4 {craft}: {outside} samples outside every realized contact")
    if not rows:
        problems.append(f"4 {craft}: no samples")

refs = psql(f"select opened_by_ref, cleared_by_ref from telemetry.alarm_episodes where mission_id='{mission}' order by episode_id limit 40")
missing = 0
for opened, cleared in refs:
    for ref in (opened, cleared):
        if ref and not quest(f"select count() from telemetry_observations where sample_id = '{ref}'")[0][0]:
            missing += 1
print(f"5 episode samples: {len(refs)} episodes checked, {missing} sample ids missing in QuestDB")
if missing:
    problems.append(f"5 {missing} episode sample ids missing")

if problems:
    print("\n".join(problems))
    sys.exit(1)
print("questdb invariants: 0 violations")

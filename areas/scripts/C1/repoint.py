#!/usr/bin/env python3
"""Repoints callers of the deleted Cadence.Control.Contacts top module to the owning top module.
Usage: repoint.py <repo root>. Prints every file touched and every use it could not place."""
import os, re, subprocess, sys

root = sys.argv[1]
OWN = {}
for owner, names in {
    "Schedule": "persist_scheduled_contact fetch_scheduled_contact list_scheduled_contacts list_contact_actions persist_realized_contact fetch_realized_contact fetch_realized_contacts list_realized_contacts next_contact_scheduler_wakeup list_contact_scheduler_wakeups contact_scheduler_projection await_scheduler_settled resolve_contact_paths resolve_contact_paths_many list_contact_revisions list_open_contacts",
    "Bookings": "review_provider_reservation_resolution resolve_provider_reservation fetch_provider_reservation approve_provider_change reject_provider_change acknowledge_provider_change fetch_provider_change_approval provider_pass_ended? uplink_leg_dropped? uplink_leg_drops uplink_booking_keys execute_schedule_command search_single_bookings single_booking_routes reserve_single_booking record_booking_resolution booking_resolution_for_item record_booking_cancel_result reconcile_provider_reservation attest_provider_booking put_operator_resolution cancel_provider_booking",
    "Settlement": "scid_mismatch_entries scid_mismatch_most? scid_mismatch_raised? scid_mismatch_lifecycle scid_mismatch_retire_after_s journal_retention_ms contact_start_window_state second_connections_refused listener_refusals",
    "Execution": "command_window release_candidates reconcile realize_scheduled_contact cancel_scheduled_contact start_realized_contact end_realized_contact_early stop_realized_contact abandoned_provider_groups abandoned_provider_count expired_provider_abandonments",
}.items():
    for n in names.split():
        OWN[n] = owner

files = subprocess.check_output(
    ["git", "grep", "-l", "-e", "Control.Contacts", "--", "apps", "dev", "scripts", "docs"],
    cwd=root, text=True).split()
ALIAS = re.compile(r"^([ \t]*)alias Cadence\.Control\.Contacts(?:, as: (\w+))?[ \t]*$", re.M)
for f in files:
    if not f.endswith((".ex", ".exs", ".py", ".md")):
        continue
    p = os.path.join(root, f)
    s = open(p).read()
    o = s
    used = set()
    def _unused(name, text):
        def repl(m):
            fn = m.group(2)
            if fn not in OWN:
                print("UNPLACED", f, name + "." + fn); return m.group(0)
            used.add(OWN[fn]); return m.group(1) + OWN[fn] + "." + fn
        return re.sub(r"(?<![\w.])(" + name + r")\.([a-z_]+[?!]?)(?=[(/ ,)\n])", lambda m: repl(m) if True else m.group(0), text)
    names = []
    for m in ALIAS.finditer(s):
        names.append(m.group(2) or "Contacts")
    for name in set(names):
        s = fix("(" + name + ")", s) if False else s
    # per alias name rewrite
    for name in set(names):
        pat = re.compile(r"(?<![\w.])" + name + r"\.([a-z_]+[?!]?)(?=[(/ ,)\n]|$)")
        def r2(m):
            fn = m.group(1)
            if fn not in OWN:
                print("UNPLACED", f, name + "." + fn); return m.group(0)
            used.add(OWN[fn]); return OWN[fn] + "." + fn
        s = pat.sub(r2, s)
    # fully qualified
    def r3(m):
        fn = m.group(1)
        if fn not in OWN:
            print("UNPLACED", f, "Cadence.Control.Contacts." + fn); return m.group(0)
        return "Cadence.Control." + OWN[fn] + "." + fn
    s = re.sub(r"Cadence\.Control\.Contacts\.([a-z_]+[?!]?)", r3, s)
    if names:
        state = [True]
        def r4(m):
            if state[0]:
                state[0] = False
                owners = sorted(used)
                if owners:
                    return "\n".join(m.group(1) + "alias Cadence.Control." + x for x in owners)
            return "\0DEL"
        s = ALIAS.sub(r4, s)
        s = s.replace("\0DEL\n", "").replace("\0DEL", "")
    if s != o:
        open(p, "w").write(s)
        print("fixed", f, sorted(used))

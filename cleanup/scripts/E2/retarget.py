#!/usr/bin/env python3 -I
"""E2: retarget callers of the Cadence.Dashboards facade to the focused services.

Run from the repo root: python3 -I cleanup/scripts/E2/retarget.py
"""
import re, subprocess, sys

M = {
 "decode_document!": ("DocumentCodec", "decode!"),
 "decode_document": ("DocumentCodec", "decode"),
 "export_document": ("DocumentCodec", "encode"),
 "export_bundle": ("DocumentCodec", "encode_bundle"),
 "validate_export_bundle": ("DocumentCodec", "decode_import"),
 "load_document!": ("DocumentCodec", "load!"),
 "migrate_document_map": ("DocumentCodec", "migrate_map"),
 "clone_document": ("Documents", "clone"),
 "import_document": ("Documents", "import"),
 "validate_document": ("Contracts", "validate_document"),
 "validate_publish_readiness": ("Contracts", "validate_publish_readiness"),
 "validate_dashboard_request": ("Contracts", "validate_request"),
 "validate_dashboard_plan_result": ("Contracts", "validate_plan_result"),
 "validate_dashboard_resolve_result": ("Contracts", "validate_resolve_result"),
 "validate_dashboard_source_capabilities": ("Contracts", "validate_source_capabilities"),
 "validate_dashboard_source_facts": ("Contracts", "validate_source_facts"),
 "validate_dashboard_source_result": ("Contracts", "validate_source_result"),
 "validate_dashboard_planned_source_request": ("Contracts", "validate_planned_source_request"),
 "summarize_dashboard_source_execution": ("Diagnostics", "summarize_source_execution"),
 "dashboard_source_capability_posture_events": ("Diagnostics", "source_capability_posture_events"),
 "record_dashboard_source_capability_postures": ("Diagnostics", "record_source_capability_postures"),
 "list_dashboard_source_capability_posture_events": ("Diagnostics", "list_source_capability_posture_events"),
 "dashboard_lifecycle_status": ("Lifecycle", "status"),
 "dashboard_version_action": ("Lifecycle", "version_action"),
 "persist_document": ("Documents", "persist"),
 "update_document": ("Documents", "update"),
 "fetch_document": ("Documents", "fetch"),
 "fetch_published_document": ("Documents", "fetch_published"),
 "fetch_document_for_mode": ("Documents", "fetch_for_mode"),
 "list_documents": ("Documents", "list"),
 "list_dashboard_summaries": ("Documents", "list_summaries"),
 "list_archived_dashboard_summaries": ("Documents", "list_archived_summaries"),
 "list_dashboard_user_preferences": ("Personalization", "list_preferences"),
 "set_dashboard_starred": ("Personalization", "set_starred"),
 "record_dashboard_view": ("Personalization", "record_view"),
 "archive_document": ("Documents", "archive"),
 "restore_document": ("Documents", "restore"),
 "delete_document": ("Documents", "delete"),
 "save_dashboard_investigation_preset": ("Personalization", "save_preset"),
 "list_dashboard_investigation_presets": ("Personalization", "list_presets"),
 "fetch_dashboard_investigation_preset": ("Personalization", "fetch_preset"),
 "delete_dashboard_investigation_preset": ("Personalization", "delete_preset"),
 "list_versions": ("Documents", "list_versions"),
 "fetch_version": ("Documents", "fetch_version"),
 "publish_document": ("Documents", "publish"),
 "revert_document": ("Documents", "revert"),
 "list_lifecycle_events": ("Lifecycle", "list_events"),
 "fetch_lifecycle_event": ("Lifecycle", "fetch_event"),
 "list_open_comparison_review_requests": ("Lifecycle", "list_open_comparison_reviews"),
 "dashboard_comparison_review_queue": ("Lifecycle", "comparison_review_queue"),
 "record_dashboard_comparison_review_request": ("Lifecycle", "record_comparison_review_request"),
 "record_dashboard_comparison_review_resolution": ("Lifecycle", "record_comparison_review_resolution"),
 "record_dashboard_health_snapshot": ("Lifecycle", "record_health_snapshot"),
 "record_dashboard_publish_readiness_check": ("Lifecycle", "record_publish_readiness_check"),
}
names = "|".join(sorted((re.escape(k) for k in M), key=len, reverse=True))
# `fun!` names end in ! so no trailing \b; for others require a non-identifier char after.
use = re.compile(r"(?<![\w.])((?:Cadence\.)?Dashboards)\.(" + names + r")(?![\w?!])")

files = subprocess.check_output(
    ["git", "ls-files", "apps", "packages", "dev", "scripts", "config"], text=True).split()
files = [f for f in files if f.endswith((".ex", ".exs")) and f != "apps/cadence/lib/cadence/dashboards.ex"]
changed = 0
for f in files:
    src = open(f).read()
    if "Dashboards." not in src:
        continue
    needed = []
    def sub(m):
        mod, fn = M[m.group(2)]
        if mod not in needed:
            needed.append(mod)
        return f"{mod}.{fn}"
    new = use.sub(sub, src)
    if new == src:
        continue
    lines = new.split("\n")
    def alias_lines():
        return [i for i, l in enumerate(lines) if re.match(r"\s*alias ", l)]
    adds = []
    for mod in needed:
        own = [l for l in lines if re.match(r"\s*alias ", l)]
        if any("Cadence.Dashboards" in l and re.search(r"\b%s\b" % mod, l) for l in own):
            continue
        if any(re.search(r"[.{ ,]%s\b" % mod, l) for l in own):
            # clash with another alias: use the full name
            new = "\n".join(lines)
            new = re.sub(r"(?<![\w.])%s\.(?=[a-z])" % mod, "", new) if False else new
            sys.exit(f"alias clash for {mod} in {f}")
        adds.append(f"alias Cadence.Dashboards.{mod}")
    # drop the facade alias if no bare `Dashboards.` use remains
    body_after = "\n".join(l for l in lines if not re.match(r"\s*alias Cadence\.Dashboards$", l))
    still = re.search(r"(?<![\w.])Dashboards\.", re.sub(r"alias [^\n]*", "", body_after))
    idx = [i for i, l in enumerate(lines) if re.match(r"\s*alias Cadence\.Dashboards$", l)]
    if idx and not still:
        i = idx[0]
        indent = re.match(r"\s*", lines[i]).group(0)
        lines[i:i+1] = [indent + a for a in adds]
    elif idx:
        i = idx[0]
        indent = re.match(r"\s*", lines[i]).group(0)
        lines[i+1:i+1] = [indent + a for a in adds]
    else:
        al = alias_lines()
        if al:
            i = al[0]
            indent = re.match(r"\s*", lines[i]).group(0)
            lines[i:i] = [indent + a for a in adds]
        elif adds:
            print("NO ALIAS ANCHOR", f, adds)
            continue
    open(f, "w").write("\n".join(lines))
    changed += 1
    print("updated", f, needed)
print("files changed:", changed)

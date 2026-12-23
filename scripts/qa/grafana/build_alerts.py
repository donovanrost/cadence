#!/usr/bin/env python3
"""Generate dev/grafana/provisioning/alerting/cadence-qa-targets.yaml from docs/qa/targets.json.

Run from the repo root: python3 scripts/qa/grafana/build_alerts.py. Every rule carries the labels
`target` (a dotted path into targets.json) and `target_unit` (ms, s, ratio): the ExUnit test
GrafanaQaTargetsTest reads the provisioned file, resolves each `target`, and fails when a threshold
drifts from the number the user approved. No notification channel: rules show in Grafana's Alerting UI.
"""
import json
import pathlib
import yaml

ROOT = pathlib.Path(__file__).resolve().parents[3]
T = json.loads((ROOT / "docs/qa/targets.json").read_text())
OUT = ROOT / "dev/grafana/provisioning/alerting/cadence-qa-targets.yaml"
CONSOLE = '{service_name="cadence-console"}'
SPANS = 'traces_spanmetrics_latency_bucket{span_kind="SPAN_KIND_SERVER"'


def rule(uid, title, ds, expr, threshold, target, unit, summary, window=900, for_="5m", loki=False, kind="screen"):
    model_a = {"editorMode": "code", "expr": expr, "intervalMs": 1000, "maxDataPoints": 43200, "refId": "A"}
    if loki:
        model_a.update({"queryType": "instant"})
    else:
        model_a.update({"instant": True, "range": False, "legendFormat": "__auto"})
    return {
        "uid": uid,
        "title": title,
        "condition": "C",
        "for": for_,
        "noDataState": "OK",
        "execErrState": "Error",
        "annotations": {
            "summary": summary,
            "description": f"Threshold from docs/qa/targets.json `{target}` (P1, DEC-P1-1).",
        },
        "labels": ({"severity": "qa", "area": kind, "basis": target} if unit == "count"
                   else {"severity": "qa", "area": kind, "target": target, "target_unit": unit}),
        "data": [
            {"refId": "A", "relativeTimeRange": {"from": window, "to": 0}, "datasourceUid": ds, "model": model_a},
            {
                "refId": "B", "relativeTimeRange": {"from": 0, "to": 0}, "datasourceUid": "__expr__",
                "model": {"datasource": {"type": "__expr__", "uid": "__expr__"}, "expression": "A",
                          "reducer": "last", "refId": "B", "type": "reduce"},
            },
            {
                "refId": "C", "relativeTimeRange": {"from": 0, "to": 0}, "datasourceUid": "__expr__",
                "model": {
                    "conditions": [{"evaluator": {"params": [threshold], "type": "gt"}, "operator": {"type": "and"},
                                    "query": {"params": ["C"]}, "reducer": {"params": [], "type": "last"}, "type": "query"}],
                    "datasource": {"type": "__expr__", "uid": "__expr__"}, "expression": "B", "refId": "C", "type": "threshold",
                },
            },
        ],
    }


def ready(cls, cold):
    path = "cold_ready_p95_ms" if cold else "warm_ready_p95_ms.reference"
    target = f"screen.{path}.{cls}" if cold else f"screen.{path}.{cls}"
    node = T["screen"]["cold_ready_p95_ms"][cls] if cold else T["screen"]["warm_ready_p95_ms"]["reference"][cls]
    temp = "cold" if cold else "warm"
    expr = (f'quantile_over_time(0.95, {CONSOLE} |= "screen_ready" | logfmt | type="screen_ready" '
            f'| context_class="{cls}" | context_cold="{"true" if cold else "false"}" | unwrap value_ready_ms [15m]) by (context_view)')
    return rule(f"qa-screen-{temp}-ready-{cls}", f"Screens: {temp} ready p95 over target ({cls})", "loki", expr, node, target, "ms",
                f"A {cls}-class screen's {temp} ready p95 is over {node} ms in the last 15 minutes.", loki=True)


screen_rules = [ready(c, cold) for cold in (False, True) for c in ("ops", "setup", "admin", "data")]
screen_rules.append(rule(
    "qa-screen-never-ready", "Screens: a screen never became ready", "loki",
    f'sum by (context_view) (count_over_time({CONSOLE} |= "screen_never_ready" | logfmt | type="screen_never_ready" [15m]))',
    0, "screen.never_ready_ms", "count",
    f"A screen did not become ready within {T['screen']['never_ready_ms']} ms.", loki=True, for_="0s"))
screen_rules.append(rule(
    "qa-screen-boot", "Screens: boot p95 over target", "loki",
    f'quantile_over_time(0.95, {CONSOLE} |= "screen_ready" | logfmt | type="screen_ready" | context_cold="true" | unwrap value_boot_ms [15m]) by (context_view)',
    T["screen"]["boot_ms"], "screen.boot_ms", "ms", f"Boot (shell ready) p95 is over {T['screen']['boot_ms']} ms.", loki=True))
screen_rules.append(rule(
    "qa-screen-inp", "Screens: INP p75 over target", "loki",
    f'quantile_over_time(0.75, {CONSOLE} |= "web-vitals" | logfmt | type="web-vitals" | value_inp != "" | unwrap value_inp [30m]) by (view_name)',
    T["screen"]["inp_ms"], "screen.inp_ms", "ms", f"Interaction to Next Paint p75 is over {T['screen']['inp_ms']} ms.", window=1800, loki=True))
screen_rules.append(rule(
    "qa-screen-cls", "Screens: CLS p75 over target", "loki",
    f'quantile_over_time(0.75, {CONSOLE} |= "web-vitals" | logfmt | type="web-vitals" | value_cls != "" | unwrap value_cls [30m]) by (view_name)',
    T["screen"]["cls"], "screen.cls", "ratio", f"Cumulative Layout Shift p75 is over {T['screen']['cls']}.", window=1800, loki=True))

e = T["endpoint"]["p95_ms"]
sm = f'{SPANS}'
def p95(selector, by):
    return f'histogram_quantile(0.95, sum by (le, {by}) (rate(traces_spanmetrics_latency_bucket{{{selector}}}[5m])))'

endpoint_rules = [
    rule("qa-endpoint-read-p95", "Endpoints: read route p95 over the loosest read class", "mimir",
         p95('span_kind="SPAN_KIND_SERVER", http_route!="", http_request_method="GET"', "http_route"),
         e["data"]["reference"] / 1000, "endpoint.p95_ms.data.reference", "s",
         f"A GET route's server p95 is over {e['data']['reference']} ms (the data class, the loosest read target).",
         window=600, kind="endpoint"),
    rule("qa-endpoint-write-p95", "Endpoints: write route p95 over target", "mimir",
         p95('span_kind="SPAN_KIND_SERVER", http_route!="", http_request_method=~"POST|PUT|PATCH|DELETE"', "http_route"),
         e["write"]["reference"] / 1000, "endpoint.p95_ms.write.reference", "s",
         f"A write route's server p95 is over {e['write']['reference']} ms.", window=600, kind="endpoint"),
    rule("qa-channel-join-p95", "Endpoints: channel join p95 over target", "mimir",
         p95('span_name="cadence.channel.join"', "span_name"),
         e["channel_join"]["reference"] / 1000, "endpoint.p95_ms.channel_join.reference", "s",
         f"A channel join's p95 is over {e['channel_join']['reference']} ms.", window=600, kind="endpoint"),
    rule("qa-channel-snapshot-p95", "Endpoints: first snapshot p95 over target", "mimir",
         p95('span_name="cadence.channel.snapshot"', "span_name"),
         e["first_snapshot"]["reference"] / 1000, "endpoint.p95_ms.first_snapshot.reference", "s",
         f"A channel's first snapshot p95 is over {e['first_snapshot']['reference']} ms.", window=600, kind="endpoint"),
]

doc = {
    "apiVersion": 1,
    "groups": [
        {"orgId": 1, "name": "cadence-qa-screens", "folder": "Cadence", "interval": "1m", "rules": screen_rules},
        {"orgId": 1, "name": "cadence-qa-endpoints", "folder": "Cadence", "interval": "1m", "rules": endpoint_rules},
    ],
}
header = ("# GENERATED by scripts/qa/grafana/build_alerts.py from docs/qa/targets.json (F3). Do not edit by hand:\n"
          "# the thresholds are the user's approved targets; GrafanaQaTargetsTest keeps them equal.\n"
          "# Local only: no contact point or notification policy; the rules show in Grafana's Alerting UI.\n")
OUT.write_text(header + yaml.safe_dump(doc, sort_keys=False, width=140))
print(f"wrote {OUT.relative_to(ROOT)}: {len(screen_rules)} screen rules, {len(endpoint_rules)} endpoint rules")

#!/usr/bin/env python3
"""Generate the F3 dashboards under dev/grafana/provisioning/dashboards/json/ from docs/qa/targets.json.

Run from the repo root: python3 scripts/qa/grafana/build_dashboards.py
Target lines on the screens dashboard are the numbers in targets.json (GrafanaQaTargetsTest checks).
"""
import json
import re
import pathlib

ROOT = pathlib.Path(__file__).resolve().parents[3]
T = json.loads((ROOT / "docs/qa/targets.json").read_text())
OUT = ROOT / "dev/grafana/provisioning/dashboards/json"
# The areas `cadence.area` takes (F3b): the areas of the architecture's area map (the schema names), then
# the edge and the visible fallback.
AREAS = sorted(set(re.findall(r"\{:(\w+), :\w+\}", (ROOT / "apps/cadence_platform/priv/architecture/area_map.exs").read_text())))

MIMIR = {"type": "prometheus", "uid": "mimir"}
LOKI = {"type": "loki", "uid": "loki"}
TEMPO = {"type": "tempo", "uid": "tempo"}

_id = [0]


def next_id():
    _id[0] += 1
    return _id[0]


def grid(x, y, w, h):
    return {"x": x, "y": y, "w": w, "h": h}


def row(title, y):
    return {"type": "row", "title": title, "collapsed": False, "gridPos": grid(0, y, 24, 1), "id": next_id(), "panels": []}


def thresholds(steps):
    return {"mode": "absolute", "steps": [{"color": c, "value": v} for c, v in steps]}


def loki_q(ref, expr, legend="", instant=False):
    q = {"refId": ref, "datasource": LOKI, "expr": expr, "legendFormat": legend, "editorMode": "code",
         "queryType": "instant" if instant else "range"}
    return q


def prom_q(ref, expr, legend="", instant=False, exemplar=False, fmt=None):
    q = {"refId": ref, "datasource": MIMIR, "expr": expr, "legendFormat": legend, "editorMode": "code",
         "instant": instant, "range": not instant, "exemplar": exemplar}
    if fmt:
        q["format"] = fmt
    return q


def tempo_q(ref, query, kind="range", legend="{{label}}"):
    q = {"refId": ref, "datasource": TEMPO, "query": query, "queryType": "traceql", "limit": 20, "tableType": "traces",
         "metricsQueryType": kind, "legendFormat": legend}
    if kind == "search":
        q.pop("metricsQueryType")
        q["queryType"] = "traceql"
    return q


def ts(title, targets, x, y, w, h, unit="short", desc="", ds=MIMIR, steps=None, line=False, min_=None, stacking=False):
    defaults = {"unit": unit, "custom": {"lineWidth": 1, "fillOpacity": 8, "showPoints": "never", "spanNulls": True}}
    if min_ is not None:
        defaults["min"] = min_
    if stacking:
        defaults["custom"]["stacking"] = {"mode": "normal", "group": "A"}
    if steps:
        defaults["thresholds"] = thresholds(steps)
        defaults["custom"]["thresholdsStyle"] = {"mode": "line+area" if line else "line"}
    return {"type": "timeseries", "title": title, "description": desc, "datasource": ds, "targets": targets, "id": next_id(),
            "gridPos": grid(x, y, w, h), "fieldConfig": {"defaults": defaults, "overrides": []},
            "options": {"legend": {"displayMode": "table", "placement": "bottom", "calcs": ["max", "mean"]},
                        "tooltip": {"mode": "multi", "sort": "desc"}}}


def table(title, targets, x, y, w, h, ds, transformations=None, desc="", overrides=None, unit="short"):
    return {"type": "table", "title": title, "description": desc, "datasource": ds, "targets": targets, "id": next_id(),
            "gridPos": grid(x, y, w, h), "fieldConfig": {"defaults": {"unit": unit, "custom": {"align": "auto"}}, "overrides": overrides or []},
            "options": {"showHeader": True, "cellHeight": "sm"}, "transformations": transformations or []}


def text(title, content, x, y, w, h):
    return {"type": "text", "title": title, "id": next_id(), "gridPos": grid(x, y, w, h),
            "options": {"mode": "markdown", "content": content}}


def logs(title, expr, x, y, w, h):
    return {"type": "logs", "title": title, "datasource": LOKI, "id": next_id(), "gridPos": grid(x, y, w, h),
            "targets": [loki_q("A", expr)], "options": {"showTime": True, "wrapLogMessage": True, "sortOrder": "Descending", "enableLogDetails": True}}


def dashboard(uid, title, desc, tags, variables, panels, links=None):
    return {
        "annotations": {"list": [{"builtIn": 1, "datasource": {"type": "grafana", "uid": "-- Grafana --"}, "enable": True,
                                  "hide": True, "iconColor": "rgba(0, 211, 255, 1)", "name": "Annotations & Alerts", "type": "dashboard"}]},
        "description": desc, "editable": True, "fiscalYearStartMonth": 0, "graphTooltip": 1, "id": None,
        "links": links or [], "refresh": "30s", "schemaVersion": 41, "tags": tags,
        "templating": {"list": variables}, "time": {"from": "now-1h", "to": "now"}, "timepicker": {}, "timezone": "browser",
        "title": title, "uid": uid, "version": 1, "weekStart": "", "panels": panels,
    }


def query_var(name, label, ds, query, multi=True, regex="", all_value=".*", kind="loki"):
    return {"name": name, "label": label, "type": "query", "datasource": ds,
            "definition": query, "query": {"query": query, "refId": "var"} if kind == "prom" else {"query": query, "refId": "var", "queryType": 1} if False else {"query": query, "refId": "var"},
            "refresh": 2, "includeAll": True, "multi": multi, "allValue": all_value, "regex": regex,
            "current": {"text": "All", "value": "$__all"}, "sort": 1, "options": []}


def area_var():
    values = AREAS + ["unknown"]
    return {"name": "area", "label": "Data area", "type": "custom", "query": ",".join(values), "multi": False, "includeAll": False,
            "current": {"text": "fleet", "value": "fleet"}, "options": [{"text": a, "value": a, "selected": a == "fleet"} for a in values]}


S = T["screen"]
CLASSES = ["ops", "setup", "admin", "data"]
CONSOLE = '{service_name="cadence-console"}'
STACK = 'session_attr_cadence_stack=~"$stack"'
VIEW = 'context_view=~"$view"'


def ready_sel(extra=""):
    return f'{CONSOLE} |= "screen_ready" | logfmt | type="screen_ready" | {STACK} | {VIEW}{extra}'


def ready_q(ref, q, cls, cold, by="context_view", legend=None):
    extra = ' | context_class="%s" | context_cold="%s"' % (cls, cold)
    expr = (f'quantile_over_time({q}, {ready_sel(extra)} '
            f'| unwrap value_ready_ms [$__auto]) by ({by})')
    return loki_q(ref, expr, legend or f"{{{{{by}}}}} p{int(q*100)}")


def vital_ts(title, field, unit, x, y, w, steps=None, desc=""):
    sel = f'{CONSOLE} |= "web-vitals" | logfmt | type="web-vitals" | {STACK} | value_{field} != "" | view_name=~"$view"'
    targets = [loki_q("A", f'quantile_over_time(0.75, {sel} | unwrap value_{field} [$__auto]) by (view_name)', "{{view_name}} p75"),
               loki_q("B", f'quantile_over_time(0.95, {sel} | unwrap value_{field} [$__auto]) by (view_name)', "{{view_name}} p95")]
    return ts(title, targets, x, y, w, 8, unit=unit, ds=LOKI, steps=steps, desc=desc)


def screens():
    panels, y = [], 0
    panels.append(text("What this shows", (
        "Browser data from Grafana Faro, sent to Alloy and stored in Loki as logfmt (`{service_name=\"cadence-console\"}`). "
        "Faro is on only when the stack was started with `CADENCE_DEV_FARO=1`; a stack without it sends nothing and these panels are empty. "
        "**Ready** is F2a's mark: route resolved, shell ready, no remote read pending, first live frame applied, frame presented. "
        "Target lines are the **reference fleet** (500 spacecraft) numbers in `docs/qa/targets.json`; the alert rules use the same numbers. "
        "Cold means the first load of the page; warm means a client-side navigation. Percentiles are over the dashboard's time range window per point."), 0, y, 24, 3))
    y += 3
    panels.append(row("Ready per view (all views)", y)); y += 1
    base = lambda cold: ready_sel(f' | context_cold="{cold}"')
    def q(ref, qq, cold):
        return loki_q(ref, f'quantile_over_time({qq}, {base(cold)} | unwrap value_ready_ms [$__range]) by (context_view, context_class)', "", instant=True)
    cnt = lambda ref, cold: loki_q(ref, f'sum by (context_view, context_class) (count_over_time({base(cold)} [$__range]))', "", instant=True)
    tx = [{"id": "merge", "options": {}},
          {"id": "organize", "options": {"excludeByName": {"Time": True},
                                         "renameByName": {"context_view": "View", "context_class": "Class", "Value #A": "warm p50", "Value #B": "warm p95",
                                                          "Value #C": "warm loads", "Value #D": "cold p50", "Value #E": "cold p95", "Value #F": "cold loads"}}},
          {"id": "sortBy", "options": {"sort": [{"field": "warm p95", "desc": True}]}}]
    panels.append(table("Ready time per view: p50, p95 and loads, warm and cold (ms)",
                        [q("A", 0.5, "false"), q("B", 0.95, "false"), cnt("C", "false"), q("D", 0.5, "true"), q("E", 0.95, "true"), cnt("F", "true")],
                        0, y, 24, 9, LOKI, tx,
                        desc="One row per view over the selected range. Compare warm p95 with the class target (panels below).",
                        overrides=[{"matcher": {"id": "byRegexp", "options": "(warm|cold) p(50|95)"}, "properties": [{"id": "unit", "value": "ms"}, {"id": "decimals", "value": 0}]}]))
    y += 9
    for temp, cold in (("warm", "false"), ("cold", "true")):
        panels.append(row(f"{temp.capitalize()} ready p95 against the class target", y)); y += 1
        for i, cls in enumerate(CLASSES):
            target = S["warm_ready_p95_ms"]["reference"][cls] if temp == "warm" else S["cold_ready_p95_ms"][cls]
            p = ts(f"{temp.capitalize()} ready, {cls} class (target {target} ms)",
                   [ready_q("A", 0.95, cls, cold), ready_q("B", 0.5, cls, cold)], i * 6, y, 6, 8, unit="ms", ds=LOKI,
                   steps=[("green", None), ("red", target)], desc=f"target-line: {temp} {cls}")
            panels.append(p)
        y += 8
    panels.append(row("Boot and never-ready", y)); y += 1
    boot = f'{CONSOLE} |= "screen_ready" | logfmt | type="screen_ready" | {STACK} | {VIEW} | context_cold="true"'
    panels.append(ts(f"Boot p95 (target {S['boot_ms']} ms)", [loki_q("A", f'quantile_over_time(0.95, {boot} | unwrap value_boot_ms [$__auto]) by (context_view)', "{{context_view}}")],
                     0, y, 12, 8, unit="ms", ds=LOKI, steps=[("green", None), ("red", S["boot_ms"])]))
    nr = f'sum by (context_view) (count_over_time({CONSOLE} |= "screen_never_ready" | logfmt | type="screen_never_ready" | {STACK} | {VIEW} [$__auto]))'
    panels.append(ts(f"Screens never ready (after {S['never_ready_ms']} ms)", [loki_q("A", nr, "{{context_view}}")], 12, y, 12, 8, ds=LOKI, min_=0,
                     desc="Empty is the good state: no screen has hit the never-ready limit."))
    y += 8
    panels.append(row("Web vitals per view (p75 and p95)", y)); y += 1
    panels.append(vital_ts("LCP (ms)", "lcp", "ms", 0, y, 12, desc="Largest Contentful Paint. No target in targets.json; shown for the record."))
    panels.append(vital_ts(f"INP (ms, target {S['inp_ms']})", "inp", "ms", 12, y, 12, steps=[("green", None), ("red", S["inp_ms"])],
                           desc="Interaction to Next Paint; reported when the page is hidden or after an interaction."))
    y += 8
    panels.append(vital_ts(f"CLS (target {S['cls']})", "cls", "none", 0, y, 12, steps=[("green", None), ("red", S["cls"])]))
    panels.append(vital_ts("TTFB (ms)", "ttfb", "ms", 12, y, 12))
    y += 8
    panels.append(row("Long tasks", y)); y += 1
    lt = f'sum by (view_name) (count_over_time({CONSOLE} | logfmt | event_name=~".*(longtask|long_task|long-task).*" | {STACK} [$__auto]))'
    panels.append(ts(f"Long tasks per view (max {S['long_task_max_ms']} ms)", [loki_q("A", lt, "{{view_name}}")], 0, y, 24, 8, ds=LOKI, min_=0,
                     desc="Main-thread tasks over 50 ms, one `longtask` event each (console faro/longtasks.ts), counted per view."))
    y += 8
    panels.append(row("Errors per view", y)); y += 1
    exc = f'{CONSOLE} |= "kind=exception" | logfmt | kind="exception" | {STACK} | view_name=~"$view"'
    panels.append(ts("Errors per view", [loki_q("A", f'sum by (view_name) (count_over_time({exc} [$__auto]))', "{{view_name}}")], 0, y, 12, 8, ds=LOKI, min_=0,
                     desc="Exceptions (`kind=exception`): Vue errors, unhandled rejections, window errors, via B2's reportError."))
    rf = f'{CONSOLE} |= "remote_failed" | logfmt | event_name="remote_failed" | {STACK}'
    panels.append(ts("Failed remote reads per view", [loki_q("A", f'sum by (view_name) (count_over_time({rf} [$__auto]))', "{{view_name}}")], 12, y, 12, 8, ds=LOKI, min_=0,
                     desc="`remote_failed` events: a screen's remote read failed and the screen shows the failure state."))
    y += 8
    panels.append(table("Errors by message", [loki_q("A", f'sum by (view_name, type, value) (count_over_time({exc} [$__range]))', "", instant=True)], 0, y, 12, 8, LOKI,
                        [{"id": "organize", "options": {"excludeByName": {"Time": True}, "renameByName": {"view_name": "View", "type": "Type", "value": "Message", "Value": "Count"}}}]))
    panels.append(logs("Latest exceptions with mapped stack", exc, 12, y, 12, 8))
    y += 8
    panels.append(row("Faro receiver (Alloy)", y)); y += 1
    panels.append(ts("Payloads received and dropped (per s)", [
        prom_q("A", 'sum by (app_name) (rate(faro_receiver_logs_total[5m]))', "logs {{app_name}}"),
        prom_q("B", 'sum(rate(faro_receiver_exceptions_total[5m]))', "exceptions"),
        prom_q("C", 'sum(rate(faro_receiver_measurements_total[5m]))', "measurements"),
        prom_q("D", 'sum by (status_code) (rate(faro_receiver_request_duration_seconds_count[5m]))', "HTTP {{status_code}}"),
    ], 0, y, 24, 8, ds=MIMIR, min_=0, desc="429 here means the receiver's rate limit dropped a payload."))
    variables = [
        # Faro's fields (session_attr_cadence_stack, view_name) are parsed from the log line, not Loki labels, so a
        # label_values query would be empty: the stack list comes from Mimir (the same cadence.stack resource
        # attribute, set from CADENCE_STACK on the app and the page), and the screen is a regex box.
        query_var("stack", "Stack", MIMIR, 'label_values(traces_spanmetrics_calls_total, cadence_stack)', kind="prom"),
        {"name": "view", "label": "Screen (route name regex)", "type": "textbox", "query": ".*", "current": {"text": ".*", "value": ".*"},
         "options": [{"selected": True, "text": ".*", "value": ".*"}]},
    ]
    links = [{"icon": "dashboard", "title": "Endpoints", "type": "link", "url": "/d/cadence-qa-endpoints/cadence-endpoints", "keepTime": True, "includeVars": False}]
    return dashboard("cadence-qa-screens", "Cadence / Screens", "Per-screen ready time against P1's targets, web vitals, long tasks and errors, from Faro data in Loki.",
                     ["cadence", "qa", "faro"], variables, panels, links)


E=T["endpoint"]["p95_ms"]
SM = 'span_kind="SPAN_KIND_SERVER", cadence_stack=~"$stack", http_route=~"$route"'
TQ = 'resource.service.name = "cadence" && resource.cadence.stack =~ "$stack" && span.http.route =~ "$route"'


def endpoints():
    panels, y = [], 0
    panels.append(text("What this shows", (
        "Server spans of the Phoenix endpoint, as span metrics in Mimir (`traces_spanmetrics_*`, labelled `http_route`, "
        "`http_request_method`, `http_response_status_code`, `cadence_stack`) and as TraceQL metrics from Tempo for the per-request database cost "
        "(`span.cadence.db.queries|ms|rows|repeated`, DEC-P2-1). Request cost is measured only on dev and test stacks (`:request_cost`). "
        "The database attributes are **not** span-metrics dimensions: they are unbounded numbers and would create a series per value; "
        "TraceQL metrics aggregate them on read with no cardinality cost. Dots on a point are exemplars: click one to open its trace in Tempo. "
        f"Reference-fleet targets (`docs/qa/targets.json`): detail {E['detail']['reference']} ms, list {E['list_page']['reference']}, "
        f"aggregate {E['aggregate']['reference']}, data {E['data']['reference']}, write {E['write']['reference']}, "
        f"channel join {E['channel_join']['reference']}, first snapshot {E['first_snapshot']['reference']}. "
        "A route's class is assigned by what it returns, which a span does not carry, so the route panels draw the loosest read line (data) and the write line."), 0, y, 24, 4))
    y += 4
    panels.append(row("Per route: table", y)); y += 1
    calls = f'sum by (http_route) (rate(traces_spanmetrics_calls_total{{{SM}}}[$__range]))'
    err = f'sum by (http_route) (rate(traces_spanmetrics_calls_total{{{SM}, http_response_status_code=~"5.."}}[$__range]))'
    hq = lambda q: f'histogram_quantile({q}, sum by (le, http_route) (rate(traces_spanmetrics_latency_bucket{{{SM}}}[$__range])))'
    tx = [{"id": "merge", "options": {}},
          {"id": "organize", "options": {"excludeByName": {"Time": True}, "renameByName": {"http_route": "Route", "Value #A": "req/s", "Value #B": "5xx/s", "Value #C": "p50", "Value #D": "p95"}}},
          {"id": "sortBy", "options": {"sort": [{"field": "p95", "desc": True}]}}]
    panels.append(table("Routes by server p95", [prom_q("A", calls, instant=True, fmt="table"), prom_q("B", f"({err}) or ({calls}) * 0", instant=True, fmt="table"),
                                                 prom_q("C", hq(0.5), instant=True, fmt="table"), prom_q("D", hq(0.95), instant=True, fmt="table")],
                        0, y, 24, 9, MIMIR, tx,
                        overrides=[{"matcher": {"id": "byRegexp", "options": "p50|p95"}, "properties": [{"id": "unit", "value": "s"}, {"id": "decimals", "value": 3}]},
                                   {"matcher": {"id": "byRegexp", "options": "req/s|5xx/s"}, "properties": [{"id": "unit", "value": "reqps"}, {"id": "decimals", "value": 3}]}]))
    y += 9
    panels.append(row("Per route: rate, errors, duration", y)); y += 1
    panels.append(ts("Request rate by route", [prom_q("A", f'sum by (http_route) (rate(traces_spanmetrics_calls_total{{{SM}}}[$__rate_interval]))', "{{http_route}}")], 0, y, 12, 8, unit="reqps", min_=0))
    panels.append(ts("Server errors (5xx) by route", [prom_q("A", f'sum by (http_route) (rate(traces_spanmetrics_calls_total{{{SM}, http_response_status_code=~"5.."}}[$__rate_interval]))', "{{http_route}}")],
                     12, y, 12, 8, unit="reqps", min_=0, desc="Empty means no request failed with a 5xx in the window."))
    y += 8
    p = lambda q, sel=SM: f'histogram_quantile({q}, sum by (le, http_route) (rate(traces_spanmetrics_latency_bucket{{{sel}}}[$__rate_interval])))'
    panels.append(ts(f"Read routes p95 (loosest read target {E['data']['reference']} ms)", [prom_q("A", p(0.95, SM + ', http_request_method="GET"'), "{{http_route}}", exemplar=True)],
                     0, y, 12, 9, unit="s", steps=[("green", None), ("red", E["data"]["reference"] / 1000)], min_=0, desc="Exemplars (dots) link to the trace in Tempo."))
    panels.append(ts(f"Write routes p95 (target {E['write']['reference']} ms)", [prom_q("A", p(0.95, SM + ', http_request_method=~"POST|PUT|PATCH|DELETE"'), "{{http_route}}", exemplar=True)],
                     12, y, 12, 9, unit="s", steps=[("green", None), ("red", E["write"]["reference"] / 1000)], min_=0, desc="Empty until a write request has run."))
    y += 9
    panels.append(ts("Server p50 by route", [prom_q("A", p(0.5), "{{http_route}}", exemplar=True)], 0, y, 24, 8, unit="s", min_=0))
    y += 8
    panels.append(row("Per route: database cost per request (TraceQL metrics)", y)); y += 1
    for i, (title, expr, unit, desc) in enumerate([
        ("Queries per request, p95", f"{{ {TQ} && span.cadence.db.queries != nil }} | quantile_over_time(span.cadence.db.queries, .95) by (span.http.route)", "short", ""),
        ("Database time per request, average (ms)", f"{{ {TQ} && span.cadence.db.ms != nil }} | avg_over_time(span.cadence.db.ms) by (span.http.route)", "ms",
         "Query plus decode time. Average, not p95: Tempo 2.10's quantile_over_time reads integer and duration values, not the float attribute `cadence.db.ms` (DEC-F3-3). The slowest-requests table below lists the individual values."),
        ("Rows read per request, p95", f"{{ {TQ} && span.cadence.db.rows != nil }} | quantile_over_time(span.cadence.db.rows, .95) by (span.http.route)", "short", ""),
        ("Repeated statement executions per request, max", f"{{ {TQ} && span.cadence.db.repeated != nil }} | max_over_time(span.cadence.db.repeated) by (span.http.route)", "short", "The N+1 signal (DEC-P2-2): executions of statements that ran more than 3 times in one request. 0 is healthy."),
    ]):
        panels.append(ts(title, [tempo_q("A", expr)], (i % 2) * 12, y + (i // 2) * 8, 12, 8, unit=unit, ds=TEMPO, min_=0, desc=desc))
    y += 16
    panels.append(table("Slowest requests (open a trace)", [tempo_q("A", f'{{ {TQ} && duration > 100ms }} | select(span.http.route, span.cadence.db.queries, span.cadence.db.ms, span.cadence.db.rows, span.cadence.db.repeated)', kind="search")],
                        0, y, 24, 9, TEMPO, desc="Requests over 100 ms; click the trace id to open the waterfall."))
    y += 9
    panels.append(row("By product area (`cadence.area`, F3b)", y)); y += 1
    area_note = ("`cadence.area` is one attribute on every span of the one deployable (`service.name = cadence`): the console route's area on the request span, "
                 "the area whose Postgres schema a query reads on its Ecto span, the channel's area on its channel span. `web` is the console edge itself, `unknown` is a "
                 "value nothing mapped (a statement naming no area schema, such as `begin`/`commit`), never a dropped span.")
    SA = 'span_kind="SPAN_KIND_SERVER", cadence_stack=~"$stack"'
    panels.append(ts("Request rate by area", [prom_q("A", f'sum by (cadence_area) (rate(traces_spanmetrics_calls_total{{{SA}}}[$__rate_interval]))', "{{cadence_area}}")],
                     0, y, 12, 8, unit="reqps", min_=0, desc=area_note, stacking=True))
    panels.append(ts("Request p95 by area", [prom_q("A", f'histogram_quantile(0.95, sum by (le, cadence_area) (rate(traces_spanmetrics_latency_bucket{{{SA}}}[$__rate_interval])))', "{{cadence_area}}", exemplar=True)],
                     12, y, 12, 8, unit="s", min_=0, desc="Server time of the requests whose route belongs to the area."))
    y += 8
    CA = 'span_kind="SPAN_KIND_CLIENT", span_name=~"cadence.repo.query.*", cadence_stack=~"$stack"'
    panels.append(ts("Database time by the data's area (seconds per second)", [prom_q("A", f'sum by (cadence_area) (rate(traces_spanmetrics_latency_sum{{{CA}}}[$__rate_interval]))', "{{cadence_area}}")],
                     0, y, 12, 8, unit="s", min_=0, stacking=True,
                     desc="Ecto spans by the area whose schema the statement reads. A fleet screen that reads telemetry data shows its time under `telemetry` here."))
    panels.append(ts("Queries by the data's area (per second)", [prom_q("A", f'sum by (cadence_area) (rate(traces_spanmetrics_calls_total{{{CA}}}[$__rate_interval]))', "{{cadence_area}}")],
                     12, y, 12, 8, unit="ops", min_=0, stacking=True))
    y += 8
    panels.append(ts("Per route: database time in the chosen data area, average (ms)",
                     [tempo_q("A", f"{{ {TQ} && span.cadence.db.ms.$area != nil }} | avg_over_time(span.cadence.db.ms.$area) by (span.http.route)")],
                     0, y, 12, 8, unit="ms", ds=TEMPO, min_=0, desc="Choose the data area with the Area variable. Request spans carry `cadence.db.ms.<area>` and `cadence.db.rows.<area>` for each area a statement read (DEC-F3b-1); they are attributes read by TraceQL, not span-metrics dimensions."))
    panels.append(ts("Per route: rows read in the chosen data area, p95",
                     [tempo_q("A", f"{{ {TQ} && span.cadence.db.rows.$area != nil }} | quantile_over_time(span.cadence.db.rows.$area, .95) by (span.http.route)")],
                     12, y, 12, 8, ds=TEMPO, min_=0))
    y += 8
    panels.append(ts("Channel steps by area (per second)", [prom_q("A", f'sum by (cadence_area, span_name) (rate(traces_spanmetrics_calls_total{{span_name=~"cadence.channel.(join|snapshot)", cadence_stack=~"$stack"}}[$__rate_interval]))', "{{cadence_area}} {{span_name}}")],
                     0, y, 24, 8, unit="ops", min_=0))
    y += 8
    panels.append(row("Channels: joins and snapshots", y)); y += 1
    cs = 'span_kind!="SPAN_KIND_CLIENT", cadence_stack=~"$stack"'
    ch = lambda q, name: f'histogram_quantile({q}, sum by (le, span_name) (rate(traces_spanmetrics_latency_bucket{{span_name="cadence.channel.{name}", cadence_stack=~"$stack"}}[$__rate_interval])))'
    panels.append(ts(f"Channel join p95 (target {E['channel_join']['reference']} ms)", [prom_q("A", ch(0.95, "join"), "join p95", exemplar=True), prom_q("B", ch(0.5, "join"), "join p50")],
                     0, y, 12, 8, unit="s", steps=[("green", None), ("red", E["channel_join"]["reference"] / 1000)], min_=0))
    panels.append(ts(f"First snapshot p95 (target {E['first_snapshot']['reference']} ms)", [prom_q("A", ch(0.95, "snapshot"), "snapshot p95", exemplar=True), prom_q("B", ch(0.5, "snapshot"), "snapshot p50")],
                     12, y, 12, 8, unit="s", steps=[("green", None), ("red", E["first_snapshot"]["reference"] / 1000)], min_=0))
    y += 8
    panels.append(ts("Channel joins and snapshots per second", [prom_q("A", f'sum by (span_name) (rate(traces_spanmetrics_calls_total{{span_name=~"cadence.channel.(join|snapshot)", cadence_stack=~"$stack"}}[$__rate_interval]))', "{{span_name}}")],
                     0, y, 12, 8, unit="ops", min_=0))
    panels.append(ts("Channel step duration by channel, p95 (TraceQL)", [tempo_q("A", f'{{ resource.service.name = "cadence" && resource.cadence.stack =~ "$stack" && name =~ "cadence.channel.(join|snapshot)" }} | quantile_over_time(duration, .95) by (name, span.cadence.channel.name)')],
                     12, y, 12, 8, unit="s", ds=TEMPO, min_=0, desc="`cadence.channel.name` is a fixed word (mission, fleet, view, ...), never a topic id."))
    y += 8
    panels.append(ts("Channel database cost per step, p95 queries", [tempo_q("A", '{ resource.service.name = "cadence" && resource.cadence.stack =~ "$stack" && name =~ "cadence.channel.(join|snapshot)" && span.cadence.db.queries != nil } | quantile_over_time(span.cadence.db.queries, .95) by (name, span.cadence.channel.name)')],
                     0, y, 24, 8, ds=TEMPO, min_=0))
    variables = [
        query_var("stack", "Stack", MIMIR, 'label_values(traces_spanmetrics_calls_total, cadence_stack)', kind="prom"),
        query_var("route", "Route", MIMIR, 'label_values(traces_spanmetrics_calls_total{span_kind="SPAN_KIND_SERVER", http_route!=""}, http_route)', kind="prom"),
        area_var(),
    ]
    links = [{"icon": "dashboard", "title": "Screens", "type": "link", "url": "/d/cadence-qa-screens/cadence-screens", "keepTime": True},
             {"icon": "dashboard", "title": "Database", "type": "link", "url": "/d/cadence-qa-database/cadence-database", "keepTime": True},
             {"icon": "external link", "title": "Traces drilldown", "type": "link", "url": "/a/grafana-exploretraces-app/explore", "keepTime": True}]
    return dashboard("cadence-qa-endpoints", "Cadence / Endpoints", "Per route: rate, errors, p50/p95 from span metrics, database cost per request from TraceQL metrics, channels, exemplars.",
                     ["cadence", "qa", "traces"], variables, panels, links)


def database():
    md = (
        "## Database statements\n\n"
        "Statement statistics (`pg_stat_statements`, D4) are **not reachable from Grafana**: the shared Homebrew Postgres has no "
        "`shared_preload_libraries` entry yet (`scripts/db/enable_statement_stats.sh` and a Postgres restart, which the orchestrator owns), "
        "and Grafana has no Postgres datasource (the shared Grafana container is not recreated by F3).\n\n"
        "Until then, run the report from the worktree whose stack you measure:\n\n"
        "```\nscripts/db/top_statements.sh reset  --db cadence_dev_<slug>__<slot>\n# ... drive the stack ...\n"
        "scripts/db/top_statements.sh report --db cadence_dev_<slug>__<slot> --out ~/qa-artifacts/<node>/db\n```\n\n"
        "It writes `top-statements.txt` and `.json`: top statements by total time, calls and mean time, with normalised SQL.\n\n"
        "What Grafana can show today is the **per-request** database cost: queries, database time, rows and repeated statements "
        "on the [Endpoints dashboard](/d/cadence-qa-endpoints/cadence-endpoints), and the individual `cadence.repo.query:*` spans in "
        "any trace (Tempo)."
    )
    panels = [text("Top statements", md, 0, 0, 14, 14),
              ts("Slowest repo query spans by table, p95 (TraceQL)", [tempo_q("A", '{ resource.service.name = "cadence" && resource.cadence.stack =~ "$stack" && name =~ "cadence.repo.query.*" } | quantile_over_time(duration, .95) by (name)')],
                 14, 0, 10, 14, unit="s", ds=TEMPO, min_=0, desc="From the Ecto spans of dev and test stacks; a stand-in until D4's statement stats are reachable.")]
    CA = 'span_kind="SPAN_KIND_CLIENT", span_name=~"cadence.repo.query.*", cadence_stack=~"$stack"'
    panels += [
        row("By the data's area (`cadence.area` on Ecto spans, F3b)", 14),
        ts("Query time by area (seconds per second)", [prom_q("A", f'sum by (cadence_area) (rate(traces_spanmetrics_latency_sum{{{CA}}}[$__rate_interval]))', "{{cadence_area}}")],
           0, 15, 8, 8, unit="s", min_=0, stacking=True,
           desc="The area is the schema of the first relation the statement names. `unknown` is a statement that names none (`begin`, `commit`, `SELECT 1`)."),
        ts("Queries per second by area", [prom_q("A", f'sum by (cadence_area) (rate(traces_spanmetrics_calls_total{{{CA}}}[$__rate_interval]))', "{{cadence_area}}")],
           8, 15, 8, 8, unit="ops", min_=0, stacking=True),
        ts("Query p95 by area", [prom_q("A", f'histogram_quantile(0.95, sum by (le, cadence_area) (rate(traces_spanmetrics_latency_bucket{{{CA}}}[$__rate_interval])))', "{{cadence_area}}", exemplar=True)],
           16, 15, 8, 8, unit="s", min_=0),
        ts("Slowest query spans by area, p95 (TraceQL)", [tempo_q("A", '{ resource.service.name = "cadence" && resource.cadence.stack =~ "$stack" && name =~ "cadence.repo.query.*" } | quantile_over_time(duration, .95) by (span.cadence.area)')],
           0, 23, 24, 8, unit="s", ds=TEMPO, min_=0, desc="Reads the spans directly, so it works before Tempo's span-metrics dimension exists."),
    ]
    variables = [query_var("stack", "Stack", MIMIR, 'label_values(traces_spanmetrics_calls_total, cadence_stack)', kind="prom")]
    return dashboard("cadence-qa-database", "Cadence / Database", "Top statements: how to run the report (D4), plus repo query spans.", ["cadence", "qa", "database"], variables, panels,
                     [{"icon": "dashboard", "title": "Endpoints", "type": "link", "url": "/d/cadence-qa-endpoints/cadence-endpoints", "keepTime": True}])


for name, d in (("cadence-qa-screens", screens()), ("cadence-qa-endpoints", endpoints()), ("cadence-qa-database", database())):
    path = OUT / f"{name}.json"
    path.write_text(json.dumps(d, indent=2) + "\n")
    print(path.relative_to(ROOT), sum(1 for p in d["panels"] if p["type"] != "row"), "panels")

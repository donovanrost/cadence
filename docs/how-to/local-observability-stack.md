# Local observability stack (OTel → Alloy → Mimir/Loki/Tempo → Grafana)

One shared LGTM stack (Loki, Grafana, Tempo, Mimir, fed by Grafana Alloy) serves every
worktree on the machine. It is the `cadence-observability` Docker Compose project, defined
in the root `docker-compose.yml`.

```
docker compose up -d mimir alloy tempo loki grafana      # start (from any worktree)
docker compose stop mimir alloy tempo loki grafana       # stop; data stays in the volumes
docker compose ps                                        # status
```

The project name is fixed by `name: cadence-observability` in the compose file, so every
checkout addresses the same containers instead of creating one project per directory. Run
the commands from a long-lived checkout: the config files (`dev/mimir`, `dev/alloy`, ...)
are bind-mounted from the directory that started the stack, and removing that worktree
breaks the next restart (the data does not depend on it).

Data lives in named Docker volumes (`cadence-obs-mimir`, `-tempo`, `-loki`, `-alloy`,
`-grafana`), not under `./var`. They survive container recreation and worktree removal.
Retention is 7 days for metrics, logs and traces. For a clean slate:

```
docker compose rm -sf mimir alloy tempo loki grafana
docker volume rm cadence-obs-mimir cadence-obs-alloy cadence-obs-tempo cadence-obs-loki cadence-obs-grafana
```

## Topology

One backend per signal; Grafana's drilldown apps each query their own backend:

```
Cadence (any worktree) ──OTLP :4318/:4317──▶ alloy ─┬─metrics─▶ mimir   ◀─┐
Browser (Grafana Faro) ──HTTP :12347───────▶       ─┼─logs────▶ loki    ◀─┼─ grafana
                                                    └─traces──▶ tempo   ◀─┘
tempo metrics-generator ──remote write (span metrics, service graphs, exemplars)──▶ mimir
```

| Service | Image | Host ports |
| --- | --- | --- |
| `alloy` | `grafana/alloy` | 4317 (OTLP gRPC), 4318 (OTLP HTTP), `127.0.0.1:12347` (Faro receiver), `127.0.0.1:12345` (Alloy UI, `/metrics`) |
| `mimir` | `grafana/mimir` (monolithic) | `127.0.0.1:9090` (PromQL under `/prometheus`, OTLP under `/otlp`) |
| `loki` | `grafana/loki` (monolithic) | 3100 (query API) |
| `tempo` | `grafana/tempo` (monolithic) | 3200 (query API) |
| `grafana` | `grafana/grafana` | 3000 (UI, anonymous admin, no login) |

The split exists because Grafana's queryless Drilldown apps are wired to Grafana's own
backends: Logs Drilldown requires Loki (LogQL), Traces Drilldown requires Tempo (TraceQL),
Metrics Drilldown accepts a Prometheus-type datasource (Mimir). Tempo is pinned to 2.x
because Tempo 3 moved TraceQL metrics behind its Kafka-based live-store, which is too
heavy for local dev. Tempo is the trace system of record; its metrics generator writes
`traces_spanmetrics_*` and `traces_service_graph_*` to Mimir, with exemplars that link a
latency bucket to a trace.

Mimir names OTLP metrics with the Prometheus conventions (dots become underscores, units
and `_total` are appended) and promotes `service.name`, `deployment.environment.name`,
`cadence.stack` and `cadence.dev.slot` to labels on every sample (`service_name`,
`cadence_stack`, ...). Other resource attributes are only on `target_info`.

## Pointing the apps at it

`dev/stack up` exports OTLP to `http://127.0.0.1:4318` when that port answers at the time of
`up` (otherwise exporting stays off). Start the shared stack first. Every stack carries
`OTEL_RESOURCE_ATTRIBUTES=deployment.environment.name=development,cadence.stack=<slug>,cadence.dev.slot=<slot>,service.instance.id=<slug>`,
where `<slug>` is the stack's name (worktree directory plus slot, the same name as its
database and QuestDB container). Find one stack's data:

| Signal | Query |
| --- | --- |
| Metrics | `beam_memory_usage_bytes{cadence_stack="<slug>"}` |
| Traces | TraceQL `{ resource.cadence.stack = "<slug>" }`; span metrics label `cadence_stack` |
| Logs | LogQL `{service_name="cadence", cadence_stack="<slug>"}` |

`CADENCE_DEV_OTLP_ENDPOINT` overrides the endpoint for `dev/stack` (empty disables).

To run Phoenix by hand instead, export OTLP from the BEAM to Alloy:

```
cd apps/cadence_web
OTEL_SERVICE_NAME=cadence \
OTEL_RESOURCE_ATTRIBUTES=deployment.environment.name=development \
OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318 \
CADENCE_TELEMETRY_CURRENT_VALUE_STORE=postgres \
mix phx.server
```

Cadence uses OTLP/HTTP and appends the standard `/v1/traces`, `/v1/metrics`, and `/v1/logs`
signal paths to the configured endpoint. When `OTEL_EXPORTER_OTLP_ENDPOINT` is
absent or empty, network exporting is disabled and Cadence runs without an
exporter.

## Exercise the full contact and telemetry path

After starting the observability stack, run the SRE demo from the web
composition root:

```
cd apps/cadence_web
mix cadence.db.migrate

OTEL_SERVICE_NAME=cadence-sre-demo \
OTEL_RESOURCE_ATTRIBUTES=deployment.environment.name=development \
OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318 \
CADENCE_OTEL_METRICS_EXPORT_INTERVAL_MS=1000 \
CADENCE_OTEL_METRICS_SAMPLE_INTERVAL_MS=1000 \
CADENCE_OTEL_MISSION_HEALTH_INTERVAL_MS=1000 \
mix run --no-start ../../dev/dashboard_ops_demo.exs
```

The script persists a uniquely named organization, mission, spacecraft, source
endpoint, packet binding, two published native dashboards, dashboard-management
assets, operational context, and a scheduled telemetry contact. The normal
contact scheduler realizes the contact, opens a real TCP downlink adapter on an
ephemeral port, and connects the Cadence simulator at 2 Hz. The resulting TM
frames travel through CCSDS extraction, ingress archives, current-value
projection, and telemetry persistence. See
[Run the Dashboard and Ops Demo](run-dashboard-ops-demo.md) for the presenter
walkthrough.

The standalone demo uses the Postgres compatibility ingress archive, protocol
record archive, and current-value backend. This keeps the shared live
projection's packet/evidence provenance intact while allowing the simulator
process and Phoenix process to see the same point values. Start Phoenix with
`CADENCE_TELEMETRY_CURRENT_VALUE_STORE=postgres` as shown above; the default ETS
backend is node-local and is appropriate only when ingestion and dashboard
reads happen in the same BEAM node.

Leave the command running while using the
[Cadence / SRE Overview](http://localhost:3000/d/cadence-sre-overview/cadence-sre-overview)
dashboard. Select `cadence-sre-demo` as the service and the mission ID printed by
the script. The script also prints the authenticated Cadence dashboard URL,
which contains live five-minute trends and current-value tiles for the APID 42
uptime and battery-voltage points. Press Ctrl-C twice to stop it.

Optional controls:

- `CADENCE_SRE_DEMO_RATE_HZ` (default `2.0`)
- `CADENCE_SRE_DEMO_CONTACT_SECONDS` (default `3600`)
- `CADENCE_SRE_DEMO_LOG_LEVEL` (default `info`)
- `CADENCE_SRE_DEMO_RUN_ID` (defaults to a unique integer; set it only when
  deliberately reusing the same persisted demo objects)

- Bandit spans cover the complete HTTP request lifecycle.
- Phoenix adds route spans.
- Ecto adds query spans without recording SQL statements.
- A bounded Logger handler sends batched OTLP protobuf records to Alloy.
- A bounded metrics reporter aggregates `:telemetry` events and periodic runtime
  samples, then sends OTLP protobuf metrics to Alloy.

Operational instrumentation lives under `Cadence.Platform.Observability` and
`CadenceWeb.Observability`. `Cadence.Telemetry` remains reserved for spacecraft
telemetry.

### Metrics

The central metric contract is `Cadence.Platform.Observability.Metrics.Catalog`. It
includes HTTP and database golden signals, BEAM saturation, telemetry ingress
and persistence, commanding, contact scheduling, provider polling, background
jobs, and the observability exporters themselves.

Domain object IDs are intentionally excluded from metric dimensions. Mission ID
is permitted only on the bounded mission-health series. Command, contact,
provider binding, path, source endpoint, evidence, request, and trace IDs remain
available in logs and traces.

Mission health is state-aware. `cadence.telemetry.expected` becomes `1` only
while an active live realized contact includes `telemetry_downlink`. Availability
misses are recorded only in that state; silence outside an expected contact is
nominal.

Optional metrics tuning:

- `OTEL_EXPORTER_OTLP_METRICS_ENDPOINT` (complete metrics URL)
- `CADENCE_OTEL_METRICS_EXPORT_INTERVAL_MS` (default `10000`)
- `CADENCE_OTEL_METRICS_SAMPLE_INTERVAL_MS` (default `10000`)
- `CADENCE_OTEL_MISSION_HEALTH_INTERVAL_MS` (default `15000`)
- `CADENCE_TELEMETRY_FRESHNESS_GRACE_SECONDS` (default `30`)
- `CADENCE_OTEL_METRICS_MAX_QUEUE` (default `10000`)
- `CADENCE_OTEL_METRICS_MAX_SERIES` (default `5000`)
- `OTEL_EXPORTER_OTLP_METRICS_TIMEOUT` (default `5000`)

### Provider telemetry ingress traces

The provider ingress executor propagates trace context across its asynchronous
queue:

- `cadence.telemetry.ingress.enqueue` is the producer span.
- `cadence.telemetry.ingress.process` is its consumer child.
- `cadence.telemetry.ingress.resolve`, `.runtime`, and `.extract_samples` are
  processing stages. `.record_current_values` appears when that hot path runs.
- `cadence.telemetry.ingress.persist_batch` is a separate consumer trace. A
  persistence batch can combine several processing traces, so it links to every
  contributing processing span instead of choosing an arbitrary parent.

The spans record stable IDs, protocol/direction, bounded counts and sizes, and
queue-wait durations. They intentionally do not record raw packet bytes,
arbitrary provider metadata, or SQL statements.

### Logs and span events

When a log is emitted inside an active span, the OTel runtime adds
`otel_trace_id`, `otel_span_id`, and trace flags to Logger metadata. Cadence's
Logger handler converts the event to an OTLP `LogRecord`, batches it off the
calling process, and sends protobuf over HTTP to Alloy. The same fields
also remain visible in console output.

The bridge is bounded and fail-open: clients only send a message to the worker,
the in-memory queue has a fixed ceiling, exports use short retries, and an
unavailable collector does not take down Cadence. Arbitrary Logger metadata is
not exported; only trace context, code location, request ID, `cadence_event`,
bounded domain IDs, and error class cross the network.

`OTEL_EXPORTER_OTLP_LOGS_ENDPOINT` can override the complete logs URL. Otherwise
Cadence uses `OTEL_EXPORTER_OTLP_ENDPOINT` plus `/v1/logs`. Optional tuning:

- `CADENCE_OTEL_LOG_LEVEL` (default `info`)
- `CADENCE_OTEL_LOG_BATCH_SIZE` (default `100`)
- `CADENCE_OTEL_LOG_FLUSH_INTERVAL_MS` (default `1000`)
- `CADENCE_OTEL_LOG_MAX_QUEUE` (default `5000`)
- `OTEL_EXPORTER_OTLP_LOGS_TIMEOUT` (default `5000`)

Provider ingress uses stable event names for meaningful points within a span:

- `cadence.telemetry.ingress.accepted` and `.rejected`
- `cadence.telemetry.ingress.processed` and `.failed`
- `cadence.telemetry.ingress.anomalies_detected`
- `cadence.telemetry.ingress.batch_persisted` and `.persistence_failed`

Failures emit both a span event and a correlated structured log. Error
attributes contain a bounded class, not an inspected provider response or raw
telemetry. Successful high-volume work remains a span event rather than a log
line to avoid turning normal ingress into log noise.

Alloy routes each signal to its backend (config at `dev/alloy/config.alloy`): metrics go
to Mimir's OTLP endpoint, logs to Loki's native OTLP ingest (`service.name` becomes the
`service_name` index label, `cadence.stack` the `cadence_stack` label), and traces to Tempo.
Alloy's own metrics, including `faro_receiver_*`, are remote-written to Mimir.

### Browser telemetry (Grafana Faro)

Alloy's `faro.receiver` listens on `127.0.0.1:12347` (`POST /collect`). It accepts any
origin because the console origin carries the slot port, so the port is published on
loopback only and rate limited. Faro logs, events and measurements land in Loki with
`service_name="cadence-console"`; its traces go to Tempo. **Faro is off in production**: the
server renders the `<meta name="cadence-faro">` tag only when `CADENCE_FARO_URL` is set, and the
console fetches the Faro chunk (`assets/start-*.js`) only when that tag exists.

**Turning it on.** `dev/stack up` sets `CADENCE_FARO_URL=http://127.0.0.1:12347/collect`,
`CADENCE_FARO_ENVIRONMENT=development` and `CADENCE_STACK=<slug>` when the receiver answers, as it
does for OTLP. It leaves Faro off in `--review` (the reviewer's browser would post to its own
`127.0.0.1`) and in `--measure` (timed runs have Faro off); `CADENCE_DEV_FARO=1` turns it on in
those modes and builds the console with hidden source maps. `CADENCE_DEV_FARO_URL` overrides the URL
(empty disables). `CADENCE_FARO_SAMPLE_RATE` (0.0 to 1.0, default 1.0) samples sessions.

**What is sent.** A session (`session_start`), `view_changed` per navigation (the route name, never
a path), web vitals (TTFB, FCP, LCP; CLS and INP when the page is hidden or interacted with), a
`screen_ready` measurement per screen (`ready_ms`, `rest_ms`, `boot_ms` on a cold load, `remotes`,
`frames`; context `view`, `class`, `state`, `cold`), fetch spans, and unhandled errors with a mapped
stack. `traceparent` goes on same-origin `/api/v1` requests only, so a browser `fetch` span is the
parent of the Phoenix request span and its Ecto spans in Tempo. The page URL is the route pattern
(`/:org/:mission/fleet`); user, slugs, emails, UUIDs and query strings are scrubbed
(`src/observability/faro/before-send.ts`).

**Reading it.** `{service_name="cadence-console"} | logfmt | type="screen_ready"` in Loki, with
`unwrap value_ready_ms` for quantiles by `context_view`. Tempo: `{ resource.service.name = "cadence-console" }`.

**Source maps.** Build the console with `CADENCE_CONSOLE_SOURCEMAP=1`: Vite writes hidden maps (no
`sourceMappingURL`) and a plugin moves them to `var/faro-sourcemaps/<release>/` (never into
`priv/static`). The release is `<sha>-<UTC time>`, sent as Faro's `app.release`; Alloy reads
`/sourcemaps/<release>/assets/x.js.map` for frames `https://console.cadence.invalid/console/assets/x.js`
(the console rewrites production frame URLs to that origin). **The Alloy container mounts one fixed
host directory, `~/.cache/cadence/faro-sourcemaps`** (override: `CADENCE_FARO_SOURCEMAPS_DIR`, read by
`docker-compose.yml` and the build), not a worktree. The console build copies each release there, and
`dev/stack up` with `CADENCE_DEV_FARO=1` copies the newest `var/faro-sourcemaps/<release>` there too, so maps
built in any worktree are visible to the one shared Alloy. After changing the mount the stack's Alloy must be
recreated: `docker compose up -d --force-recreate alloy` (Alloy's data volume stays). The five newest releases are kept. Dev-server (Vite) frames and unknown assets pass through unmapped.

## Grafana

Provisioned datasources (`dev/grafana/provisioning/datasources/lgtm.yaml`),
one per drilldown app:

- **Mimir** (default, uid `mimir`) - Mimir's PromQL endpoint (`/prometheus`). Backs the
  **Metrics Drilldown** app (Drilldown → Metrics). Exemplars link to Tempo.
- **Loki** - backs the **Logs Drilldown** app (Drilldown → Logs); `trace_id` links to Tempo.
- **Tempo** - backs the **Traces Drilldown** app (Drilldown → Traces), including its RED
  metrics (served by Tempo's `local-blocks` processor), and links to logs and span metrics.

Grafana also provisions:

- **Cadence / SRE Overview** at
  <http://localhost:3000/d/cadence-sre-overview/cadence-sre-overview>.
- **Cadence / Ingress Load Test** at
  <http://localhost:3000/d/cadence-ingress-load-test/cadence-ingress-load-test>.
  It refreshes every five seconds and exposes bounded service, direction, and
  protocol filters plus an editable target-rate line. Its capture-journal row
  shows retained bytes versus capacity, independent processing/archive lag,
  the highest active journal utilization, admitted bitrate, and p50/p99 append
  latency split by the bounded durability profile.
- **Cadence / Screens** (`/d/cadence-qa-screens/cadence-screens`): per screen (route name), ready p50 and
  p95, warm and cold, against the class targets of `docs/qa/targets.json`; boot; never-ready; LCP, INP, CLS and
  TTFB; errors and failed remote reads per view; the Faro receiver. Data is the Faro logfmt in Loki, so it
  exists only for a stack started with `CADENCE_DEV_FARO=1`. The `Stack` variable selects `cadence.stack`.
- **Cadence / Endpoints** (`/d/cadence-qa-endpoints/cadence-endpoints`): per route rate, 5xx, p50 and p95 from
  span metrics (exemplar dots open the trace in Tempo), the per-request database cost (queries, time, rows,
  repeated statements) from TraceQL metrics on the `cadence.db.*` span attributes, the slowest requests, and
  channel joins and snapshots. The database attributes are not span-metrics dimensions (unbounded numbers
  would make a series per value); Tempo aggregates them on read.
- **Cadence / Database**: how to run `scripts/db/top_statements.sh` (D4's statement stats are not reachable
  from Grafana) and the slowest repo query spans.
- Alert rules for HTTP errors, expected-contact telemetry misses, command
  deadline misses, ingress backpressure, and OTLP export failures.
- QA target alerts (`alerting/cadence-qa-targets.yaml`, generated from `docs/qa/targets.json` by
  `scripts/qa/grafana/build_alerts.py`): warm and cold ready p95 per class, boot, never-ready, INP, CLS, route
  p95 (reads, writes), channel join and first snapshot. Local only: no contact point. The test
  `grafana_qa_targets_test.exs` fails if a threshold differs from `docs/qa/targets.json`.
- Operator response guidance in
  [`cadence-observability-runbooks.md`](cadence-observability-runbooks.md).

## Finding things quickly

Where to look when you want to see what a stack did. Grafana is <http://localhost:3000> (no login).

| Question | Where | Service name |
| --- | --- | --- |
| Is the shared stack up? | `docker compose ps` (project `cadence-observability`) | |
| A request, a Phoenix or Ecto span | Grafana Explore or Drilldown > Traces (Tempo), TraceQL `{ resource.cadence.stack = "<slug>" }` | `cadence` |
| A server log line | Drilldown > Logs (Loki), `{service_name="cadence", cadence_stack="<slug>"}` | `cadence` |
| A metric (BEAM memory, span metrics) | Drilldown > Metrics (Mimir), `beam_memory_usage_bytes{cadence_stack="<slug>"}` | `cadence` |
| What the browser saw (screen ready, vitals, errors) | Loki, `{service_name="cadence-console"} \| logfmt \| type="screen_ready"` (Faro stacks only) | `cadence-console` |
| One request's database cost | Endpoints dashboard, or the `x-cadence-db` response header | |
| Which SQL a run spent its time on | [Find slow SQL with statement stats](find-slow-sql-with-statement-stats.md); Grafana cannot show it | |

`<slug>` is the stack's name: `dev/stack status` prints it, and `dev/stack env` writes
`OTEL_RESOURCE_ATTRIBUTES` with it. A stack exports only when the shared stack was up at the time of
`dev/stack up`. Faro data exists only for a stack started with `CADENCE_DEV_FARO=1` (never in
`--measure`, which keeps Faro off for timed runs). **Faro is off in production.**

The QA dashboards, provisioned from `dev/grafana/provisioning/dashboards/json/`:

| Dashboard | URL path | Answers |
| --- | --- | --- |
| Cadence / Screens | `/d/cadence-qa-screens/cadence-screens` | Per screen ready p50 and p95 against the class targets, vitals, errors |
| Cadence / Endpoints | `/d/cadence-qa-endpoints/cadence-endpoints` | Per route rate, 5xx, p50 and p95, database cost per request, channel joins |
| Cadence / Database | `/d/cadence-qa-database/cadence-database` | Slowest repo query spans by table and by data area |

Pick the stack with the `Stack` variable at the top of each. After the targets change in
`docs/qa/targets.json`, regenerate and review the diff, then run the drift test:

```sh
python3 scripts/qa/grafana/build_alerts.py        # alerting/cadence-qa-targets.yaml
python3 scripts/qa/grafana/build_dashboards.py    # the three QA dashboards (review the diff)
cd apps/cadence_platform && mise exec -- mix test test/cadence/platform/observability/grafana_qa_targets_test.exs
```

With Grafana up, `scripts/qa/grafana/check_alerts.py` loads the rules as drafts, waits for one
evaluation, prints each rule's health and deletes them again, and `check_panels.py push|check|delete`
does the same for the dashboards' panel queries.

## Direct access

- Mimir ready: `curl localhost:9090/ready`; PromQL:
  `curl -G localhost:9090/prometheus/api/v1/query --data-urlencode 'query=up'`
- Alloy: <http://localhost:12345> (component graph), `curl localhost:12345/-/ready`
- Loki: `curl -G localhost:3100/loki/api/v1/query_range --data-urlencode 'query={service_name="cadence"}'`
- Tempo: `curl 'localhost:3200/api/search?q={resource.cadence.stack="<slug>"}&limit=5'`

When the laptop ingress overlay is included, the mutable data paths are replaced with
size-capped tmpfs mounts. Start that profile as its own project
(`docker compose -p cadence-ingress-laptop -f docker-compose.yml -f dev/ingress-benchmark/compose.laptop-tmpfs.yaml ...`),
never under `cadence-observability`, so it cannot recreate the shared stack's containers.
The observability history is then intentionally lost when the containers stop, and the
host `./var` directories and named volumes are not used.

For a durable server, Compose, or Kubernetes deployment, enable the candidate
only with an explicitly provisioned filesystem:

- `CADENCE_INGRESS_JOURNAL_ENABLED=true`
- `CADENCE_INGRESS_JOURNAL_PATH=/mounted/cadence/ingress-journal`
- `CADENCE_INGRESS_JOURNAL_MAX_BYTES` (default 8 GiB)
- `CADENCE_INGRESS_JOURNAL_SEGMENT_BYTES` (default 256 MiB)
- `CADENCE_INGRESS_JOURNAL_DURABILITY=sync` for a durability boundary, or
  `page_cache` only for an explicitly volatile test profile

The bounded load-test Compose profile overrides the path to
`/benchmark/journal` on tmpfs so it cannot consume laptop disk space.

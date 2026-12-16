# Test Suite Audit

This note records durable findings from the test-value and reliability audit. It
is intentionally narrower than a general architecture plan: the goal is to keep
future test pruning from hiding process, persistence, or isolation problems.

## Decisions so far

- A test earns its place by protecting an observable contract, an important
  boundary, or a costly regression. Tests that repeat implementation details or
  restate stronger coverage are deletion candidates.
- Browser coverage is outside the current audit gate. Focused tests,
  `mix precommit.affected`, and the root `mix precommit` remain the relevant
  verification layers.
- PostgreSQL sandbox noise is not harmless merely because assertions pass. Late
  database access is evidence that a process can outlive the test resource it
  depends on.
- Do not respond to database noise by wrapping ordinary `Repo` calls in
  GenServers. `Ecto.Repo` already owns its connection processes; application
  processes should exist for state, concurrency, scheduling, or failure
  boundaries.

## Architecture smell register

### A2. Dashboard planning has an implicit persistence step

`Cadence.Workspace.Dashboards.Engine.plan/2` and `resolve/2` call dashboard-library
resolution before planning. Resolving a reusable widget may query the database,
so a function presented as a planner is not always pure.

Desired direction is an explicit pipeline:

1. hydrate persisted references at an I/O boundary;
2. plan from a fully hydrated typed document;
3. execute source I/O;
4. materialize and validate results with pure transformations where practical.

This is a targeted seam, not evidence that all Phoenix contexts should stop
calling `Repo` directly.

Current status: the production dashboard path now enters through
`Cadence.Workspace.Dashboards.Resolution`, which owns hydration and passes a typed
`ResolutionContext` into `Engine.resolve_hydrated/2`. `Engine.plan/2` and
`Engine.resolve/2` remain compatibility conveniences, so callers that use those
APIs still opt into hydration.

### A3. Global application configuration is frequently used as dependency injection

Production modules read adapter and runtime choices from application environment,
and a meaningful set of tests temporarily mutate that environment. Those tests
must be serialized and can affect already-running processes that observe the
same global configuration.

Desired direction:

- resolve stable configuration when a supervised process starts;
- pass adapters and collaborators explicitly to pure/application functions;
- use uniquely named supervised instances when a test needs a different runtime;
- reserve `Application.put_env/3` in tests for genuine application-boot behavior.

Current status: the durable-job runtime now resolves its handler map once in
`Cadence.Application`, passes an immutable runner through its supervised tree,
and supports per-instance supervisor names. Data-source job, probe, adapter,
catalog-importer, web contact, credential, and simulator-provider
policies now have explicit composition inputs as well. Telemetry persistence and
archive policies are now captured at application/runtime composition boundaries
and passed explicitly through supervised consumers, reads, and data-management
jobs. Dashboard cache, invalidation, source-execution, readiness, circuit,
health/watermark, telemetry-read, and refresh policies are now captured once at
projection startup and reused by ticks, facts, and async work.

### A4. The core suite was globally serialized

The `cadence` test alias previously defaulted to `--max-cases 1` because the
application owns global runtimes and a shared database sandbox. This containment
hid which tests were independently isolated and made the suite slower than its
test count alone required.

Current status: three explicit concurrent 1,803-test runs and three default runs
proved the existing async cases at `--max-cases 8`, so the artificial cap was
removed while explicit caller overrides remain supported. DataCase, RuntimeCase,
and ConfigCase modules still serialize themselves; later layer-split and runtime
namespace tranches can make additional modules honestly async.

### A5. SQL-sandbox coordination is visible in production modules

(Historical.) `CadenceWeb.ScopeLoader` and dashboard resolve workers contained browser-test
sandbox ownership coordination. This keeps real asynchronous execution in tests,
but it also makes test infrastructure part of the production dependency path.

Desired direction is a narrower test adapter or boundary that preserves the
production process topology without making authentication and scope loading
responsible for Ecto sandbox ownership.

Current status: the browser-only runner now switches its existing repository
owner to SQL Sandbox shared mode before starting the endpoint. Production
session, scope-loading and dashboard resolve code no longer carries
owner keys or calls SQL Sandbox. Authentication routes and pipelines were not
changed.

### A6. Async workflow completion and process-tree ownership are misaligned

Earlier attribution found three deterministic PostgreSQL client-exit paths after
the dashboard lifecycle cleanup. They occurred when a test had observed its
intended outcome but the responsible process tree had not yet become idle:

- the contact scheduler could emit reconciliation telemetry before its durable
  projection refresh and wakeup scheduling had completed; this path is addressed
  by the scheduler settlement tranche below;
- a command lane dispatcher scheduled a zero-delay follow-up database pass after
  reporting a successful release; this path is addressed by the command-lane
  quiescence tranche below;
- simulator traffic can already be inside the TCP ingress executor or async
  persistence projector when the producer is stopped and the global mission
  runtime is torn down; this path is addressed by the provider-ingress
  quiescence tranche below.

SQL Sandbox ownership only grants these processes access to the test
transaction. It does not establish that their asynchronous work has completed.
The longer-term direction is to align supervision, work, and database-resource
lifetimes:

- give asynchronous workflows an explicit `await_idle`, `drain`, or equivalent
  completion barrier that includes downstream work rather than only the initiating
  process mailbox;
- stop producers first, stop accepting new work, drain queued and in-flight work,
  and only then stop consumers, runtime descendants, and the sandbox owner;
- ensure a test-owned process either owns the complete descendant tree or can
  synchronously track and stop any children placed under an application runtime;
- expose queue depth, in-flight work, and persistence completion as lifecycle
  state where a subsystem needs graceful shutdown;
- prefer per-test or injected runtime supervisors and registries over global
  application supervisors when integration tests need an isolated process tree;
- use the same graceful lifecycle APIs in production shutdown, mission
  reconfiguration, and tests instead of test-only sleeps or log suppression.

The scheduler, dispatcher, and simulator integration tests should be retained.
They protect valuable boundaries and are exposing incomplete lifecycle contracts,
not merely test-runner noise.

## What the current evidence does not show

- The pure library applications are not broadly coupled to Ecto.
- Direct `Repo` use is concentrated in the main application's contexts, stores,
  projections, and persistence adapters.
- The architecture dependency check currently reports no new cross-context row,
  persistence-schema, reverse-plane, or web-boundary violations.
- Therefore, a broad repository abstraction or "database process" rewrite is not
  justified by the test failures seen so far.

## Execution record

The tranche inventory, wave logs and per-tranche notes that used to follow here described
the LiveView-era test work (dashboard LiveView teardown, ConnCase cohorts, the browser-only
sandbox runner). The LiveView pages and their tests were deleted (DECISIONS #116), so that
record is no longer current; it is in git history of this file before 2026-12-09.

# Cleanup after the vibecoding months: target and scope

The DAG in [DAG.md](DAG.md) works toward this. Agents executing a node read this file,
[AGENT_GUIDE.md](AGENT_GUIDE.md) and their own node section in DAG.md.

Base: `origin/develop` at 667f21b98 (2026-12-09). Integration branch: `cleanup/integration`.
Nothing here merges into `develop` until the user says so; landing is decided after M2.

## Why

Months of parallel agent work left the gates green (credo is a zero gate, the 400-line rule has an
empty baseline, the LiveView removal is complete) but the code structurally untidy:

- modules no production code calls, kept alive only by their own tests;
- compatibility branches for data shapes nothing can produce any more (the migrations were
  re-baselined on 2026-11-26, `20261126190001_baseline.exs`);
- stale docs from the LiveView, federation and Apogee eras;
- a few real defects found on the way (dead chart actions, a per-target request loop, a drifted
  archive copy, several action buttons in one cell);
- the same thing written many times: time formatting in about 60 console files, the attention
  endpoints 5 times, severity maps, CSV escapers, pagers; delegate-only facades in the backend;
  three copies of `ProcessNamespace`; `optional_string` ×27 and `blank_to_nil` ×20.

## Principles

1. **No legacy code** (docs/TEAM.md rule 1). When something is unused, delete it and its tests.
   When a shape can't arrive any more, delete the branch that handles it. No shims.
2. **Verify before deleting.** The survey that produced this plan was static. Every deletion is
   checked against dynamic references (see AGENT_GUIDE.md) before it happens.
3. **One home per concept.** A formatter, a word map, an endpoint, a helper exists once, in the
   place the architecture docs say (backend: the owning context; console: `@/ui` formatters,
   `features/<area>/api.ts`, `apogee-ui` for shared primitives).
4. **Behaviour is preserved** unless a node says otherwise (B1, B2, B3a, B4 fix defects on purpose).
5. **Small, reviewable nodes**, each inside one Head's area where possible, so the result can later
   land as per-area PRs with that Head's review (docs/TEAM.md merge gate).

## Scope (the user approved tiers 1-3 on 2026-12-09)

- **Tier 1, pure deletions:** dead backend modules, compat branches for impossible data, console
  dead code (rollout flags, unused files), stale docs, LiveView-era wording.
- **Tier 2, defects:** chart actions that do nothing, `ValueChanges` per-target fetches, the
  record-archive retry drift, several actions in one cell.
- **Tier 3, consolidation:** console formatters, word maps, identity labels, attention endpoints,
  pagers, CSV export, debounce, endpoint placement; backend delegate facades (`Cadence`,
  `Dashboards`, `ApplicationDispatch.Registry`), `ProcessNamespace`, shared param helpers, the
  shared archive segment store.

## Out of scope (tier 4: waiting on the user's decisions)

- Retiring the ground limits lane in favour of semantic monitoring (`limits/`, `projections/telemetry_latest_limit_states*`, `control/limit_definition_kind.ex`).
  Only the modules that are already dead are deleted here (D2).
- The `Cadence.X` / `Management.X` / `Control.X` plane split: `Control.Commanding`'s
  `LegacyCommanding` alias and the delegate-only `Management.{DataSources,Commanding,Providers}`
  facades stay until the user decides whether the split is finished or dropped.
- `governance.ex`'s two binding-set storage formats.
- Console feature boundaries (cross-feature imports, promoting `changes/` and `now`'s attention
  model out of features, merging replan/resolutions/scheduling). Nodes import through a feature's
  `index.ts` as today and do not move features.

## Area owners (for the later landing review)

| tag | Head | paths |
|---|---|---|
| platform | platform | `runtime/`, `jobs/`, `persistence/`, `observability/`, `ingress_*`, `architecture/`, simulator, `dev/`, `scripts/`, CI |
| console | console | `frontend/` shell, `apogee-ui`, cross-feature console work |
| commanding | commanding | `commanding*`, approvals, grants, accounts, secrets, authz (also security review) |
| mission-model | mission-model | mission models, catalog, spacecraft, profiles, configuration, activations, applications, change sets |
| telemetry | telemetry | `telemetry/`, `projections/`, `reads/`, `limits/`, `alarms/`, `dashboards/`, `protocol/` archive |
| ground | ground | `contacts/`, `contact_planning/`, `ground_networks/`, `comms/`, providers |

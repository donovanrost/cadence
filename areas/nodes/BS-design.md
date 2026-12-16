# BS Boundary spike (design)
Status: DESIGN

## Recommendation

**Keep the checker for AZ. Do not adopt Boundary for direction and sealing.** AZ turns `--areas-strict` on and
stays on the checker's rules. Boundary is a possible later, optional addition for feature-level sealing inside
an area app (see "If it is ever adopted"), not a replacement.

Why, in one paragraph. On today's tree Boundary finds exactly the same area edges for Fleet and Contacts as the
checker (82 of 82 feature pairs, after two fixes the checker never needed). It finds no more cross-area problems,
only extra intra-layer sealing findings and 264 feature-cycle warnings. To get that result it needs 30,287
generated `deps` entries, one compiler pass restricted to a single app (otherwise cross-app sealing is silently off),
and 19% more CPU on every compile (+1.2 to +3 s wall on a no-op compile). The checker costs one run of about
18 s at the gate. Roles, plug-in exemptions and the Reads schema carve-out do not fit Boundary, so the checker keeps
them either way. Once the layout is `Cadence.<Area>.<Feature>` in one app per area, Mix already enforces area
direction and the rest of what Boundary would add is a sealing rule the checker generalises in a few lines.

## What was built (spike branch)

Branch **`areas/BS-spike`** (head `2995762dc`; never merged). It lives in the worktree
`/Users/donovanrost/.herdr/worktrees/cadence/areas-bs`. It is cut from `areas/BS`, which is cut from
`areas/integration` at `6957d9fb6`. Reproduction scripts and the probes are in `areas/spike/` on that branch.

- Boundary **0.12.0** (the current release, 2026-10-27), as `{:boundary, "~> 0.12", runtime: false}` in
  `cadence_data`, `cadence_management`, `cadence_control` and `cadence_reads` (each app has its own `deps/` and
  `mix.lock`). `cadence_platform` has none: Platform is left unclassified, which Boundary treats as allowed
  for everyone, as the area map does.
- `areas/spike/gen.exs` inserts `use Boundary, deps: [...], exports: [{Contracts, :all}]` into the top module of
  **every non-Platform feature** (298 boundaries, not only Fleet and Contacts). Deps and exports come from the area
  map and the ADR-026 section 2 matrix, written feature by feature. It had to be all features: Boundary does not
  report a reference into a module that is in no boundary, so a Fleet-to-Telemetry edge is invisible unless
  Telemetry's feature is a boundary too. Reads features export `:all` (Reads is not a sink of the checker's
  surface rule); `attention` and `mission_runtime` features are in every dep list as the matrix says.
- 17 features have no top module (`Cadence.Reads.Contacts`, `Cadence.Reads.Spacecraft`, `Cadence.Data.Dispatch`, ...).
  Boundary needs a root module to hang `use Boundary` on, so the spike added empty stub modules. The checker
  needs none.
- `mix.exs` of the four apps: `compilers: [:boundary | Mix.compilers()]` (gated, see cross-app) and
  `boundary: [default: [check: [aliases: true, apps: [...]]]]` with the cross-app lists
  (control: management, data; reads: management, control, data).

## Same-tree comparison: Fleet and Contacts

Same commit, `MIX_ENV=test`. The checker's output on the spike tree is `areas/spike/checker_output.txt`
(105 cross-area edges, 1 role edge, 1 cycle, 0 unmapped; the blocking counts are 0). "S" is every feature whose area
is Fleet or Contacts, as source or sink (52 + 44 features in today's map).

| | checker (area edges) | Boundary (`not allowed`) |
|---|---|---|
| S pairs, as first run | 82 (102 file pairs) | 79 + 1 |
| S pairs, after the two fixes below | 82 | **82, the identical set** |
| whole tree | 105 | 106 (105 identical + 1) |

Every difference, in order:

1. **Alias-only edges (3 pairs).** `Control.Supervisor -> Control.PassResultsCloseOut`, `-> UplinkQualification`
   and `Control.ProcessNamespace -> PassResultsCloseOut` are `Module` atoms in a child list or a map, with no call. The checker's
   compile graph has them; Boundary reports them only with `check: [aliases: true]`, which is off by default.
   Fix: set it in the project defaults. (Boundary's tracer does record struct expansion and calls by default;
   see the Contracts section.)
2. **A Platform-area feature inside a plane app (1 pair, Boundary-only).** `Control.ActivationExecution ->
   Management.Accountability`. The map puts `Management.Accountability` in `platform`, so the checker allows it
   from everywhere. Platform is left undeclared in the spike, so the module is in no boundary, and with
   `check: [apps: [:cadence_management]]` Boundary treats a reference to an unclassified module of a checked
   app as an error (`invalid_external_dep_call`). Fix: declare Platform-area features that live in plane apps as
   boundaries. Platform itself can stay undeclared because `cadence_platform` is not in any checked-apps list.
3. **The runtime plug-in exemption (1 pair, outside S).** `Data.SourceWatermarks -> Data.Runtime` (data_connections
   to mission_runtime). The checker allows a mission_runtime reference from a module with a `Runtime` segment under
   its feature. Boundary decides per boundary, not per module, so the feature would need the dep for all of its code.
   The only way to express it is a `Runtime` sub-boundary, which does not exist today.
4. **Role edge (1, outside S): `Data.Telemetry -> Data.SourceWatermarks`.** Boundary has no roles, so it does not
   report it; the checker's role rule stays.
5. **Sealing, which the checker does not do at the same grain.** The checker's surface rule fires only on a
   cross-layer edge into a feature's internals and has an explicit carve-out for Reads touching a schema. Boundary
   has no carve-out:
   - 48 same-layer feature pairs in S (about 150 references) reach another feature's internals, for example
     `Control.Contacts -> Control.Providers.Clients.Registry` (18 references),
     `Management.Comms -> Management.Spacecraft.SpacecraftStore` (13), `Control.Configuration ->
     Control.SpacecraftConfiguration.Active` (13), `Control.ContactPlanning -> Control.Contacts.ProviderBooking` (9).
     The checker's surface rule does not look at same-layer edges. These are real findings, new to us.
   - 16 cross-layer pairs in S, all of them Reads referencing a plane's Ecto schema module (`...Row`, `ScheduleOperation`).
     The checker allows them by design (Reads reads any schema; `schema_internal` covers every other source).
     Boundary exports apply to every dependent, so the carve-out could only be a per-feature `dirty_xrefs` list or by
     exporting the schemas to everybody, which would hide the `schema_internal` case between planes.
   - Over the whole production tree: 153 feature pairs and 881 references.
6. **Dependency cycles: 264 warnings (90 involve S).** Boundary refuses a cyclic `deps` graph between boundaries
   (`ElementSets <-> DeliveryListeners`, `Semantics <-> Alarms`, `IngressBackpressureAttention <->
   ArchiveQuarantineAttention`). Features inside one area may legally reference each other (ADR-026 section 2 bans
   only cross-area cycles, which the checker's area cycle rule reports as 1). Under today's layout an area is
   several namespaces, so it can only be written as per-feature boundaries, and they cannot depend on each other mutually.
7. **Noise.** In the test env Boundary warns `X is not included in any boundary` for 71 test-support modules and
   `Mix.Tasks.*` (needs `classify_to`); the checker reads the production graph only. Boundary re-prints all of its
   warnings (244 in control) on every compile, including a no-op one.

No Boundary finding was missing from the checker's blocking surface (0 cross-layer sealing violations outside
the Reads-schema carve-out), so neither tool finds more than the other on cross-area direction.

## Compile cost

`MIX_ENV=test`, this laptop under load (about 12 on first runs, 6 on the final ones), so wall times are noisy; CPU
seconds (user + system) are the stable figure. "Off" is the same tree with the compiler removed. The compiler runs
only in the app being compiled (see cross-app). The checker alone, run warm in `cadence_web`: about 18 s wall, 23 s CPU,
once per gate.

`mix compile --force`, median of 3:

| app | files | off, CPU / wall | on, CPU / wall | CPU |
|---|---|---|---|---|
| cadence_data | 419 | 24.9 s / 4.5 s | 26.9 s / 5.6 s | +8% |
| cadence_management | 518 | 27.8 s / 5.5 to 9 s | 32.0 s / 6.3 to 12 s | +15% |
| cadence_control | 350 | 23.1 s / 4.1 s | 27.9 s / 5.5 s | +21% |
| cadence_reads | 438 | 27.9 s / 5.2 s | 36.0 s / 7.6 to 13 s | +29% |

All four: 103.7 s to 122.8 s CPU (+18%).

Incremental `mix compile` after changing one file (3 runs each, CPU / wall):

| change | off | on |
|---|---|---|
| control, leaf file | 2.0 s / 0.9 s | 5.7 s / 2.7 s |
| control, `Control.Contacts` top module | 2.6 s / 1.3 s | 5.7 s / 2.4 s |
| reads, leaf file | 2.8 s / 1.4 s | 8.2 s / 3.8 s |
| reads, `Reads.Contacts` top module | 2.1 s / 1.0 s | 8.2 s / 4.0 s |
| management, `Management.Spacecraft` | 1.9 s / 0.8 s | 3.1 s / 1.3 s |
| control, no-op | 2.1 s / 1.0 s | 5.1 s / 2.2 s |
| reads, no-op | 2.0 s / 1.2 s | 8.1 s / 3.7 s |

The incremental cost is a fixed 1.2 to 3 s of wall per compile, independent of the change, because the compiler
rebuilds the boundary view from every loaded module of the app and its checked deps and re-checks all recorded
references after each compile, even when nothing changed. Compile time is paid by agents hundreds of times a
session; the checker is paid at the gate.

## Cross-umbrella-app references

Boundary supports references between apps that each define boundaries (it reads the dep apps' boundary
definitions from their module attributes), with caveats that decided the recommendation:

- **Direction is not checked across apps by default.** "A reference to another app's boundary is implicitly
  allowed unless strict checking is required." It is checked only when the source boundary lists the target
  app under `check: [apps: [...]]` (or is `type: :strict`, which also flags every library call). We set the
  list per app. A reference into a module of a checked app that is in no boundary is then an error.
- **Sealing across apps silently turned off while every app ran the compiler.** With the compiler enabled in all four
  apps, `mix compile` in `cadence_control` also builds its path deps `cadence_management` and `cadence_data`
  (no-op compile), and that no-op leaves empty per-app tables in Boundary's compiler state. The view for control
  then finds no boundaries in those apps and **falls back to implicit boundaries that export everything**.
  Evidence (debug print added to the compiler task): `Boundary.get(view, Cadence.Management.Spacecraft)` was
  `%{implicit?: true, exports: [Cadence.Management.Spacecraft]}` in the compile, and the real
  `exports: [{...Spacecraft.Contracts, []}]` when the same view was built in a fresh `mix run`. Probes that should have
  been flagged (an internal struct and an internal call from Control to Management) were not.
  In the same state an incremental compile flagged every cross-app reference as `not allowed`, allowed ones included.
- **Workaround, and its cost.** Run the compiler only in the app being compiled (`BOUNDARY_APP=control mix compile`;
  the other apps' `mix.exs` leave it out). Then cross-app sealing, direction and incremental compiles all behave
  (probes below). CI and every agent must compile one app at a time with that variable, and `mix compile` at the root
  checks nothing. The checker has no such constraint (it works on the whole compiled graph).
- Mix already refuses a layer app referencing a higher app (no dependency, so the module is undefined), so Boundary adds
  nothing to the upward direction. In the phase 3 layout (one app per area) Mix enforces area direction the same way;
  Boundary's direction rule would be redundant, and only sealing would be left.

## Sub-boundaries and roles

- A sub-boundary is a boundary whose module name is nested in another's. Roles today are separate namespaces
  (`Cadence.Management.X`, `Cadence.Control.X`, `Cadence.Data.X`, `Cadence.Reads.X`), so no role can be nested
  under an area, and an area is not one namespace until phase 3.
- After phase 3 an area is `Cadence.<Area>` and a feature `Cadence.<Area>.<Feature>`, but the role is not part of
  the name, so "authoring never calls runtime" and "runtime only reaches mission runtime" cannot be stated.
- The one role rule with a namespace is the plug-in rule: `Cadence.<Area>.Runtime.*` could be a strict sub-boundary
  with `deps: [mission runtime]`. That is the only role rule Boundary could take over, and it replaces a 5-line
  check in `Areas`.
- Features as sub-boundaries of an area boundary would give feature sealing inside an area, but a sibling reference
  must be listed in `deps` and the dep graph must be acyclic, which fails on 264 existing mutual references.
  The workable shape is one boundary per area without feature sub-boundaries, exporting each feature's top
  module and `Contracts` by name.

## Contracts structs, protocols, behaviours (probes)

Probe modules inside `Control.Contacts` (`areas/spike/probes/`, compiled with the gating above):

| probe | result |
|---|---|
| `%Management.Spacecraft.SpacecraftStore.SpacecraftRow{}` (internal schema struct, cross-app) | flagged, `not exported by its owner boundary` |
| `def f(%Management.Activations.Contracts.ApprovedActivation{})` (Contracts struct, allowed area) | allowed through `exports: [{Contracts, :all}]` |
| call to an internal function of another app's feature (`Data.Telemetry.HistoryStore`) | flagged (as direction when the area is not a dep, as sealing when it is) |
| call to an allowed feature's top module | allowed |
| `[Cadence.Data.Alarms]` atom only (not an allowed area) | flagged with `aliases: true`; invisible without it |
| `@behaviour` of an internal module of an allowed area (`Data.Capabilities.Family`) | flagged, twice (at the `@behaviour` line and the callback line) |
| `defimpl` of a protocol (`Semantics.PlanSource`) in a Contacts module, with a call into a forbidden area inside | **not checked**: the impl module is `Semantics.PlanSource.Cadence.Control...`, which is in no boundary, and Boundary skips unclassified protocol impls unless it carries `use Boundary, classify_to: ...` |

Contracts structs pass because `exports: [{Contracts, :all}]` matches by name prefix, and the exports entry does not
need a `Contracts` module to exist. The spike used the same line on every feature. The checker's Contracts purity (a
Contracts module may reference only Contracts, libraries and Platform tops) has no Boundary equivalent: an exported
module may depend on whatever its boundary depends on.

## Size of the declarations

- Today's layout: 298 `use Boundary` lines, **30,287 dep entries** (average 102, maximum 297). It cannot be written by hand
  or reviewed; it is generated from the area map by a 60-line script (`areas/spike/gen.exs`), so the area map would stay
  the source of truth and Boundary a derived artifact that must be regenerated whenever a feature moves.
- After phase 3: area `deps` would be about ten entries per app, but `exports` has no "top module of every feature
  plus Contracts" form (`exports: :all` or `{Namespace, :all}` export everything below); each area would list roughly two
  entries per feature, so about 50 per area. Also generated.
- What the checker costs for the same rules: `DependencyBoundary` (267 lines), `Layer` (141) and the area rules
  (`Areas` 327, `AreaMap` 87) are already written and tested. About 400 lines would go, none of the other rules.

## What stays in the checker either way

Reads writes and cross-schema reads, Contracts purity, library purity, raw SQL tables and schema prefix, config
inversion, role edges, the runtime plug-in exemption, the Reads schema carve-out, test placement, and the area cycle.
This is the ADR's list plus roles and the plug-in exemption, because sub-boundaries cannot express them.

## If it is ever adopted

Only after DB, only for sealing, and only if same-layer or same-area feature internals become a problem:
- one boundary per area app, no feature sub-boundaries, exports generated from the area map by a Mix task and a test
  that the generated block is current;
- the compiler enabled only in the app being compiled (the `BOUNDARY_APP` gate), CI compiling each area app that way;
- `check: [aliases: true]`, Platform-area features declared, `classify_to` for mix tasks and impls.

Cheaper first step, and what this spike found: the checker does not flag a same-layer reference into another
feature's internals (48 pairs in Fleet and Contacts). After X0 the surface rule can be generalised from "cross-layer"
to "cross-feature in another area" (area map instead of layer), and the same-layer findings can be reported
informationally. That is a follow-up for X0 or AZ, not for this node.

## For AZ

- Turn `--areas-strict` on (the DAG's "if not" branch). Role rules and area cycles blocking, 0 reported.
- No Boundary dependency, no spike code on `areas/integration`.
- Keep from the ExArchUnit and Boundary evaluations: the cycle check and the agent-written messages (already there).
- Optional for AZ: add the same-feature-in-another-area surface rule; the spike's 48 pairs show what it would find
  today (the list is in `areas/spike/` output; reproduce with `an.py` and `cmp.py`).

## Risks of the recommendation

- Compile-time feedback is better with Boundary, if a team can pay 1.2 to 3 s per compile. Agents get the same signal from
  `scripts/gate backend` (the checker takes about 18 s). If that is too slow in practice, the cheaper fix is to run the
  checker incrementally, not to add a second enforcement system.
- Boundary found same-layer sealing violations the checker cannot. If the owners want those enforced, add the rule to
  the checker (above), not a dependency.
- The numbers are from one laptop under load. The CPU figures repeated within 1 s across runs; the wall times did not.

## Where things are

- Spike branch: `areas/BS-spike` (head `2995762dc`), `areas/spike/` for the scripts, probes and the checker output.
- Raw warnings, per-app timings and comparison scripts were kept outside the repo; `areas/spike/an.py` and `cmp.py` recreate
  them from `on_C_<app>.txt` (output of `BOUNDARY_APP=<app> mix compile --force`).

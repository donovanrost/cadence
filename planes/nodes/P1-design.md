# P1 design: prefix checker and baseline
Status: DESIGN (awaiting orchestrator review; nothing implemented, no production module moved)

## 1. Summary of the decision

Replace the path ledgers in `PlaneBoundary` and `ContextBoundary` with a module-name classifier, and
enforce ADR-025 §2, §4, §5 against the compiled graph. The graph stays file-level (that is all the
Elixir compile manifest records), but every file is identified by its **primary module**, the single
column-0 `defmodule` in the file. I checked: all 1,689 core files have exactly one, and the MAP
`module` column is unique and non-empty. Everything keyed on identity (baseline, MAP fallback) is
keyed on that module name, never on a path.

Dry run on the current tree, using `planes/MAP.tsv` as the layer source: **471 wrong-way edges**
out of 8,195 production edges; **366 (78%) are owned by B0 (dashboards)**.

New code (all under `apps/cadence/lib/cadence/architecture/`, each file well under 400 lines):

| Module | Job | Lifetime |
|---|---|---|
| `Layer` | module name to `{layer, feature}`; the direction table; the §4 surface test | permanent |
| `Composition` | the fixed composition list | permanent |
| `PlaneMap` | reads `planes/MAP.tsv`, keyed by module; the temporary fallback | deleted by Z1 |
| `LegacyContext` | today's context ledger and matrix, moved out of `ContextBoundary` unchanged | deleted by Z1 |
| `Baseline` | read, diff (new / stale) and prune `planes/wrong_way_baseline.tsv` | deleted by Z1 |
| `ReadsWrites` | the AST detector for Reads' read-only rule | permanent |
| `DependencyBoundary` | orchestrates the above and produces findings | permanent, trimmed |
| `CompiledGraph` | gains `modules_by_path` (primary module per file) | permanent |

`PlaneBoundary`, `ContextBoundary`, `DashboardBoundary` are removed (`DashboardBoundary` and the
legacy context checks live on only in `LegacyContext` until Z1, see section 6).

## 2. Rule encoding

### 2.1 Layer of a module (precedence, first match wins)

1. **Web:** a file under `lib/cadence_web/` (the web project's sources) is `web`.
2. **Composition** (fixed list, may reference anything, may be referenced by anything):
   `Cadence.Application`, `Cadence.ExtensionCatalog`, `Cadence.Smoke.*`, `Mix.Tasks.*`, and the
   root `Cadence` / `CadenceWeb` modules. Nothing else. Supervisors, registries, `ProcessNamespace`,
   `Jobs.*` are not composition: they belong to their layer (section 2.5).
3. **Library:** a module defined under `packages/*`. These are not in the graph today (the graph is
   `apps/cadence` + `apps/cadence_web` only), so edges into them are never findings, and an edge out
   of `apps/` code that is "library" (L2's 96 files, still in `apps/cadence`) is checked as library.
4. **MAP fallback (temporary):** if the module is a row in `planes/MAP.tsv`, its `target_layer`
   (`dashboards:<l>` means `<l>`; `library` means library). **MAP wins over the prefix**, because a
   file still named `Cadence.Management.Settings` may target control. When a node re-homes a file
   to a layer other than its MAP row it also edits that row's `target_layer` (it already logs a
   DECISIONS entry), otherwise the checker's informational "namespace disagrees with MAP" line shows it.
5. **Prefix:** `Cadence.{Management,Control,Data,Platform,Reads}.<Feature>...`. This is the final
   rule. It also covers every module a node creates, which has no MAP row.
6. Anything else is **unclassified** (a finding, never baselined).

Z1 deletes rule 4 and `PlaneMap`; nothing else changes. Because the P2 tool rewrites the MAP
`module` column along with every other text file, a moved module keeps its row; after the move MAP
and prefix agree, so rule 4 and rule 5 give the same answer. Deleted modules leave a stale row,
which is ignored (not an error).

Feature = the segment after the layer (`Cadence.Control.Commanding.Queue` has feature `Commanding`).
A module that is just `Cadence.Control` (no feature) is a finding `no_feature`.

### 2.2 Direction (ADR-025 §2)

| From | May reference |
|---|---|
| web | web, reads, management, control, data, platform, library |
| reads | reads, management, control, data, platform, library |
| control | control, management, data, platform, library |
| management | management, platform, library |
| data | data, platform, library |
| platform | platform, library |
| library | library |

An edge not in the table is a finding of kind `direction`. A composition source or sink is exempt
from direction. This is the only check that has a baseline today.

### 2.3 Public surface (ADR-025 §4)

For a cross-layer edge whose sink is a plane module (`management`, `control`, `data`), the sink
file's primary module must be `Cadence.<Layer>.<Feature>` (exactly) or start with
`Cadence.<Layer>.<Feature>.Contracts.`. Platform and library sinks are exempt (no surface rule
there in the ADR). Reads as a sink is only reachable from web, which may use all of it.
Violation kind: `surface`.

The population is large: **1,446 cross-layer edges are in an allowed direction** today
(control to management 473, reads to management 371, reads to control 143, web to reads 138,
reads to data 89, web to control 79, web to management 74, control to data 68, web to data 11).
None of them can be judged now, because no plane file has its final name yet. So the rule is
**enforced per sealed feature** (open question 1): `planes/sealed_features.txt` lists
`Layer.Feature` entries (for example `Control.Commanding`). Edges into a listed feature are held to
the rule; edges into any other feature are only counted on an informational line. The node that
designs a feature's top module and `Contracts.*` adds the feature in the same commit as the fixes.
Z1 replaces the list with "every feature" and requires zero.

### 2.4 Reads, schemas and "read-only" (ADR-025 §4/§5)

*Which modules are schemas.* A module whose file contains `use Ecto.Schema` and a `schema "..."`
line (a table-backed schema; 211 files `use Ecto.Schema`, 202 are `*Row`). Detected by scanning the
sink file, not by name.

*What Reads may do.* A Reads file referencing another layer's schema module is exempt from the
surface rule for that sink (it may use any plane's schemas). It is not exempt from `direction`
(Reads may reference every plane, so it never trips direction anyway).

*How read-only is detected.* The compiled graph has no call-level information, so a pure graph
check can't tell `Repo.all(from r in Row)` from `Repo.update_all(Row, ...)`. The proxy:
parse the Reads source file's AST (`Code.string_to_quoted`), resolve aliases, and for each foreign
schema module `M` the file references, flag `reads_write` when, **inside one function clause**,
`M` (as `%M{}`, `from x in M`, or a `M.changeset`-style call) appears together with any of
`Repo.insert|insert!|update|update!|delete|delete!|insert_all|update_all|delete_all|insert_or_update|insert_or_update!`
or `Ecto.Multi.*`. It deliberately does not flag Reads writing its own projection tables, and does
not try to follow a changeset built in one function and written in another (a helper hides it).
That residual gap is accepted: Reads' own tests and review cover it, and the cost of a data-flow
analysis is not worth it for a rule with this few real cases.

Measured with the simpler file-level version: Reads (target) files reference 15 foreign schemas
through 20 edges from 13 files; only 2 of the 13 contain any Repo write at all
(`dashboards/settings_store.ex`, `dashboards/snapshots.ex`, both B0, both really update dashboard
rows). Expect at most 2 baselined `reads_write` entries; B0 deletes them.

A Reads call to a plane's top module that writes is not a schema use and is not this rule: that is
the supported way ("a button beside a read calls the owning plane").

### 2.5 MAP rows that need a rule

- `dashboards:data|management|reads`: the suffix is the layer (draft; B0 owns the real split).
- `library`: layer library.
- MAP target `composition` for rows that are **not** on the fixed list. There are 14, which would
  otherwise exempt their inbound edges (that hides, for example, `Runtime.ProcessNamespace`). I
  propose P1 edits those MAP rows' `target_layer` (orchestrator may veto, open question 3):

  | Module (node) | Layer |
  |---|---|
  | `Applications.Registry` (M2), `Extensions.Registry` (M2) | management |
  | `DataSources.ProbeScheduler` (C7) | management |
  | `Control.ProcessNamespace`, `Control.Supervisor` (C5) | control |
  | `Runtime.ProcessNamespace`, `Runtime.Supervisor` (RN) | data (see open question 2) |
  | `Projections.Supervisor` (R1) | reads |
  | `Jobs.{Dispatcher,Runner,Supervisor,Worker}`, `Platform.{RootComposition,Supervisor}` (PF1) | platform |

- The three `?` rows (`Contacts.KnownAtom` C2, `Management.DataSources.Writes` and
  `.PlatformBindings` C7: today's "adapter" class). They need a layer or they fail as unclassified.
  Dry run assumed control, management, management. Open question 4.
- Files not in MAP at all (lib/mix, `lib/cadence.ex`) are covered by the composition rule.

## 3. Baseline

**Location:** `planes/wrong_way_baseline.tsv` (Z1 deletes it with `planes/`).

**Format:** one edge per line, tab separated, four columns, `#` comment header:

```
# node	kind	source_module	sink_module
B0	direction	Cadence.Dashboards.Sources.Foo	Cadence.Projections.Bar
```

- `kind` is `direction`, `surface` or `reads_write`.
- **Identity is `kind|source_module|sink_module`.** Not paths, not the reference label
  (runtime/export/compile can change without the dependency changing), not the layer pair
  (derivable). `node` is the owner, informational and printed on failures: it is the MAP `node` of
  the source module when generated.
- Compared as a set, so the P2 tool's rewriting may reorder lines. `--prune` writes it back sorted.

**Why this survives moves.** The move tool rewrites full module names in text files across the
repo including `planes/`. Every column of the baseline that needs rewriting is a full module name,
delimited by tabs and newlines. A prefix move such as `Cadence.Runtime.` to `Cadence.Data.` or an
exact one rewrites both ends of an entry, so the entry follows the code and stays "the same
edge". A source moved but its sink not yet is also fine, the two columns move independently. Needs
from P2 (please confirm with P2, it is being built in parallel): (a) text files under `planes/`
are in the rewrite set, `.tsv` included; (b) matching is on module boundaries (so
`Cadence.Runtime` does not rewrite `Cadence.RuntimeFoo`), and applies at start and end of a field;
(c) the tool also rewrites the MAP `module` column (the same rule gives that). It does **not** need
to update the MAP `path` column: the checker never reads it (it is stale after a move and only
documentation; a nicety if P2 wants it).

**Check semantics.**
- *New:* any `direction`, `surface` or `reads_write` finding whose identity is not in the baseline fails.
- *Stale:* any baseline entry whose identity no longer matches a finding fails (edge removed,
  source or sink module gone, or the edge became allowed). This is how nodes are forced to delete
  entries when they fix them, and how the baseline only shrinks.
- Unclassified modules, `no_feature` and legacy context findings are **never** baselined, so they
  are a hard fail on first appearance.
- A node adds no entries (AGENT_GUIDE rule 3). Generation is a one-off: `mix cadence.architecture.baseline --generate`
  ships with P1, writes the file from the current findings and **refuses to run if the file
  exists**; afterwards only `--prune` (drop stale entries) exists. I will remove `--generate` once
  the file is committed, so nobody can regenerate to hide an edge.

Per-line ownership check: also fails if the `node` column disagrees with the MAP row's node for
the source module (catches hand edits).

## 4. Summary lines and the gate

The gate greps the first line containing `dependency boundaries:` and fails if anything after
`boundaries:` matches `(^|[ ,])[1-9][0-9]* `. So the baselined (tolerated) count must **not** appear
on that line, and no number other than a zero may. New output:

```
Architecture dependency boundaries: 0 new wrong-way edges, 0 stale baseline entries, 0 surface edges, 0 reads write edges, 0 unclassified modules, 0 legacy context edges.
Architecture wrong-way baseline: <N> tolerated edges (owners: B0 <n>, PF1 <n>, ...).
Architecture not yet enforced: <N> unsealed cross-layer edges, <N> modules whose namespace disagrees with MAP.
```

The first line is the only one the gate reads and it means "nothing new, nothing stale" exactly as
asked. (Mind the digits: the tolerated-edge counts live on the second line, which has no
`boundaries:`.) `surface edges` counts only sealed features; the third line is informational.

Without `--summary` the task also prints one `error: new|stale ...` line per failure with the node
tag, and the full baseline listing is not printed.

## 5. What happens to the existing checks

| Today | Under the new rules |
|---|---|
| `persistence_schema` ("schema edges"): non-persistence file referencing `lib/cadence/persistence/schemas/` | **Deleted.** That directory does not exist (dead since the persistence refactor); 0 findings forever. |
| `plane_direction` | Replaced by `direction` (section 2.2), baselined. |
| `plane_internal` ("cross-plane internal edges") | Replaced by `surface` (section 2.3), sealed features only. |
| `unclassified_plane` | Replaced by "unclassified modules" (rule 6 of 2.1), plus `no_feature`. |
| `context_schema` ("cross-context row edges", ledger of `*_row.ex` owners) | **Kept unchanged on the legacy ledger until Z1, then deleted.** 0 today; not baselined, a new one fails hard. Cross-layer row use is now covered by `direction`/`surface`/Reads exemption; a same-layer cross-feature row edge has no ADR rule (open question 5). |
| `context_direction` ("reverse-context edges", the `@allowed` matrix, `adjacent_plane_handoff?`) | **Kept unchanged on the legacy ledger until Z1, then deleted.** 0 today; hard fail. Only applies between two *unmoved* files, because the ledger is path-keyed: a moved file's path no longer matches, so it silently leaves the matrix. That is intended: the namespace feature segment replaces the context, and the ADR sets no direction between features of one layer. |
| `unclassified_context` | Applies only to unmoved files (still in the ledger); for moved files the prefix always gives a feature or `no_feature` fires. |
| `dashboard_io_boundary` (`DashboardBoundary`) | Kept (inside `LegacyContext`) until B3, same path-keyed fate. Subsumed by `direction`: dashboard source adapters are Data, which may not reference management/control. 0 today. |

Existing test files `plane_and_context_boundary_test.exs` (628 lines) and
`dependency_boundary_test.exs` (375) are rewritten for the new modules; the legacy-ledger cases
move with `LegacyContext` unchanged, and Z1 deletes them. `compiled_graph_test.exs` gains one
case for `modules_by_path`. Targeted tests only, no full suite.

## 6. Edge counts from the dry run

Method: `CompiledGraph.load!` on the current tree (MIX_ENV=test, 8,195 production file edges),
source and sink layers from `planes/MAP.tsv` with the section 2.5 overrides, `direction` rule only.
No unclassified modules once the overrides and the three `?` rows are settled.
Script: `/private/tmp/claude-501/p1/dry.exs` (reads MAP, prints by node and pair).

Wrong-way edges by owning node (source file's MAP node):

| Node | Edges | Pairs |
|---|---:|---|
| B0 | 366 | data to reads 295, management to reads 63, data to management 5, management to data 3 |
| PF1 | 32 | platform to data 16, platform to control 7, platform to reads 9 |
| L2 | 25 | library to platform 24, library to data 1 |
| EV | 22 | platform to data 14, platform to control 4, platform to management 4 |
| C2 | 7 | management to control 7 |
| C7 | 7 | management to control 4, management to reads 2, control to reads 1 |
| D1 | 4 | data to reads 4 |
| M2 | 3 | management to reads 3 |
| C5 | 2 | control to reads 2 |
| C1 | 1 | management to reads 1 |
| D2 | 1 | data to management 1 |
| M1 | 1 | management to reads 1 |
| **Total** | **471** | |

Without B0: 105. By pair, all nodes: data to reads 299, management to reads 70, platform to data 30,
library to platform 24, management to control 11, platform to control 11, platform to reads 9,
data to management 6, platform to management 4, control to reads 3, management to data 3,
library to data 1.

Surprises:
- **471 is not the orchestrator's 660.** Its script used a filename heuristic (and treated the
  `shared` class as planes); this one takes MAP.tsv verbatim. B0 is 366 here against "about 400",
  and the non-dashboard remainder is 105 against about 260. I did not reconcile them line by line;
  the MAP-based number is the one the checker will compute, so it is the baseline.
- **ProcessNamespace is not a big problem.** Inbound edges to `Runtime.ProcessNamespace` are
  data 31, control 4 (both allowed) and platform 1 (wrong-way: 1 edge). `Control.ProcessNamespace`:
  control 6, platform 1. ADR-025 places ProcessNamespace in Platform but DAG node RN moves it to
  `Data.ProcessNamespace`; if it ends up in Platform those 4+ control/platform edges and the 1
  wrong-way vanish. Open question 2.
- **No edge from management or data into `Applications.Registry`/`ExtensionCatalog` is wrong-way**,
  but reads has 2 and 3 edges into them; fine (Reads may use management).
- **Platform is the worst non-dashboard source** (PF1 32 + EV 22 = 54 of 105): `platform to data`
  30, mostly operational events and observability naming runtime modules, as DAG already says.
- **Library to platform is 24**, all L2: the pure code uses ids and the JSON boundary, as L1 expects.
- **Data to reads is 299, almost all `dashboards/sources/*` using `Reads` query modules** (B0 design).
- Reads to foreign schemas: 20 edges, 15 schemas, all allowed by the exception; `reads_write`
  expected at most 2 (section 2.4).
- Surface rule population (allowed, cross-layer, plane or reads sink): 1,446 edges, not judgeable yet.

## 7. Implementation plan (after approval)

1. `CompiledGraph.modules_by_path/…` (primary module per file) plus test.
2. `Layer`, `Composition`, `PlaneMap`, `LegacyContext`, `ReadsWrites`, `Baseline`, new `DependencyBoundary`; new mix flags `--summary` unchanged, plus the one-off `mix cadence.architecture.baseline --generate|--prune`.
3. Edit the MAP rows listed in 2.5, add `planes/sealed_features.txt` (empty to start), generate and commit `planes/wrong_way_baseline.tsv` (471 lines).
4. Delete `PlaneBoundary`, `ContextBoundary`, `DashboardBoundary` (their content lives on in `LegacyContext`), rewrite the two test files, update `docs/architecture/context-dependency-policy.md` only if it names the removed modules (it does; a one-line pointer, full rewrite stays Z2).
5. Verify: `mix cadence.architecture.check` prints the zero line; hand-test that adding a fake wrong-way edge fails, and that removing a baseline fix leaves a stale entry failing; then `planes/gate backend`.

Risks: the baseline identity depends on the P2 tool rewriting `.tsv` module columns (asked above);
file-level graph means a sink file with a nested defmodule is public or not by its primary module
only; the Reads write proxy has a known helper-function gap; `PlaneMap` ignoring stale rows could
hide a typo in MAP (the informational "disagrees with MAP" line and a MAP row count check cover it).

## 8. Questions for the orchestrator

1. **Surface rule scope.** Enforce §4 only for features listed in `planes/sealed_features.txt`
   (my recommendation: the owning node seals its feature, Z1 seals everything), or record every
   surface violation as informational until Z1 and make Z1 fix them all (a node too big), or make
   moves baseline the new surface edges they create (breaks "a node adds no entries")?
2. **ProcessNamespace.** ADR-025 says Platform, DAG RN says `Data.ProcessNamespace`. Which? (It
   changes about 5 edges only; I assumed Data.)
3. **MAP edits.** May P1 edit the 14 composition rows and 3 `?` rows in `planes/MAP.tsv` (section 2.5)?
4. **The three "adapter" rows** (`Contacts.KnownAtom`; `Management.DataSources.Writes` and
   `.PlatformBindings`, which "orchestrate public owners across contexts"): confirm control,
   management, management for now, or give C2/C7 a layer.
5. **Same-layer cross-feature row edges** (today's `context_schema` rule): drop at Z1 (my
   recommendation: the ADR has no such rule and §4 covers cross-layer), or write a namespace rule
   "another feature's `*Row` module is internal" for all layers?
6. **Reads write proxy** (function-clause co-occurrence, section 2.4) acceptable, with the helper
   gap, or do you want something stricter (follow changeset variables)?
7. **P2 contract** (section 3): please have P2 confirm tsv under `planes/` is in its rewrite set
   with module-boundary matching, since my baseline's survival of moves rests on it.

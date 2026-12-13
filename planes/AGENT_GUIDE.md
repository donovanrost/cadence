# Agent guide: executing a plane-split node

You are executing one node of [DAG.md](DAG.md) toward the stage 1 end state of
[ADR-025](../docs/decisions/025-three-planes-platform-and-libraries.md). Before changing anything,
read:
- ADR-025, DAG.md (the protocol and your node's section), and the reports of your node's
  dependencies in `planes/nodes/`;
- `planes/DECISIONS.md`, because earlier nodes may have re-homed files you touch;
- the repo's `CLAUDE.md` and the ground rules in `docs/TEAM.md`;
- if your node touches `frontend/`: `frontend/AGENTS.md` and
  `frontend/apps/console/ARCHITECTURE.md`.

## Your worktree

The orchestrator gives you an absolute worktree path, already set up:
- branch `planes/<NODE-ID>`, cut from `planes/integration`;
- `mise trust` done, Elixir deps and `_build` present;
- `dev/stack env` written, so your test partition is your own;
- `frontend/node_modules` installed (only if the node may touch the console).

**The shell does not keep `cd` between commands.** Start every Bash command with
`cd <worktree> && ...`. Run tools through `mise exec --`, e.g.
`cd <wt>/apps/cadence && mise exec -- mix test test/x_test.exs`.

Edit files only under your worktree path, using absolute paths. Never edit or commit in the
orchestrator's checkout.

## Ground rules

1. **Stay in scope.** Your scope is your node's section.
   - If a file belongs in a different layer than the DAG says, move it there and log a
     `DECISIONS.md` entry.
   - If something outside scope must change to keep the gate green, make the smallest change and
     list it under "Out-of-scope edits".
   - Record adjacent problems under "Follow-ups"; don't fix them.
2. **Every move goes through the move tool.**
   - Write your manifest of `old module → new module` pairs to
     `planes/scripts/<NODE-ID>/moves.txt` and run `planes/scripts/move.exs` on it (P2 documents
     the format).
   - Commit the manifest, so the orchestrator can replay your moves onto a moved base.
   - Hand-edit only what the tool reports it couldn't do (alias collisions), and note those edits.
   - The tool rewrites every string that spells an old name, and it can't see names inside encoded
     terms. After your run, grep your diff for string literals that changed (a deliberate old
     prefix may need `planes:keep-name`, see MOVES.md) and re-encode any `term_to_binary` golden
     by hand.
   - New names follow ADR-025 §3: `Cadence.<Layer>.<Feature>...`. Pick a feature segment that
     reads as flight, not infrastructure.
3. **Fix every finding properly.** The checker has no baseline and no MAP: classification is by
   module prefix alone, and every finding fails on first appearance. A fix redesigns the dependency:
   - move the decision to the layer that owns it;
   - expose a `Contracts.*` type or a top-module function;
   - have control pass the value down in a spec;
   - or, for pure code, use the library.

   Never add a wrapper, `defdelegate` or compatibility alias. If a fix needs a design choice the
   brief doesn't settle, log it in `DECISIONS.md`. If it would change another node's scope, stop with
   a PARTIAL report.

   What `mix cadence.architecture.check` enforces (summary line: `dependency boundaries:` followed by
   counts that must all be 0, and nothing else):
   - **Direction** (ADR-025 section 2) and **unclassified modules** (no `Cadence.<Layer>.` prefix).
   - **Surface** (ADR-025 section 4): another layer may reference only a plane or Platform feature's
     top module and `Contracts.*`. This holds for every plane and Platform feature; there is no
     exemption list. Reads features are never sinks of this rule (DEC-ORCH-17.2).
   - **Composition reference**: no plane, Reads or Platform module may reference a composition module
     (`Cadence.Application`, `ExtensionCatalog`, `Smoke.*`, Mix tasks, ...) except
     `Cadence.RootComposition`. Reach an extension registry through a Platform port with a config key
     (`Platform.ExtensionPorts`, DEC-Z1c-1). The check reads compiled references, so a module name in
     a `@moduledoc` or string does not count.
   - **Contracts purity** (DEC-ORCH-20): a module under a feature's `Contracts` references only other
     `Contracts` modules, libraries and Platform top modules. Anything impure a Contracts module
     needs (a query, a timer, a config read) goes to the owning feature's top module.
   - **Schema internal**: a schema module (`use Ecto.Schema`) is internal to its feature; Reads
     reading is the one exception.
   - **Reads write**: Reads may read any schema but not write another layer's.
   - **Raw SQL tables**: the same ownership applies to table names in SQL strings and `x in "table"`
     sources (owners from `__schema__(:source)`). A statement joining several features' tables
     belongs in `Cadence.Reads` (Reads may read any table); a plane that needs it reaches it through a
     documented config port (below), never by splitting it into several queries.
   - **Config inversion** (DEC-SP-4): a `config :cadence, :key, Module` that a layer reads with
     `Application.get_env` and whose module that layer may not depend on needs a behaviour (with
     `@callback`s) in the reader's layer or in Platform whose `@moduledoc` has the line
     `Inversion (DEC-SP-4): config :cadence, :<key>`.
   - **Never trade a SQL join for Elixir-side merging to satisfy a rule.** Keep it to one statement
     where the old code had one (DEC-ORCH-8; the user cares about cost per request).

4. **Breaking changes are allowed** (greenfield, ADR-025).
   - Function shapes, API responses and console code may change when a fix needs it. Change the
     console in the same node, and run `planes/gate all`.
   - Don't break things for their own sake: the goal is the layering, not a redesign of features.
5. **Delete, don't port.** Delegate facades and `Legacy*` aliases are removed, with their callers
   pointed at the real module. Before deleting any module, search the whole worktree (`apps`,
   `packages`, `config`, `dev`, `scripts`, `frontend`, `.github`, `docs`) for:
   - its full name and its last segment;
   - its string form;
   - `Module.concat`, `apply/3`, and registry or config registrations.
6. **Do not run full test suites.** CI runs them at milestones. Run the gate plus the test files
   for everything you moved or changed; a move node's targeted set is every test file it moved.
   Before a run touching more than about 20 test files, check Postgres headroom with
   `psql -h localhost -d postgres -Atc "select count(*) from pg_stat_activity"`, and wait if it is
   above about 70.
7. **Bugs are allowed; undocumented bugs are not.** If a targeted test fails and the fix is not
   obvious and in scope, log it in `planes/BUGS.md` and move on. Never delete, weaken or skip a
   test to make it pass. A moved test asserts exactly what it asserted before; only module names
   change.
8. **No migrations in stage 1.** Table names stay. If you believe you need a schema change, stop
   and say so in the report.
9. **Never push, merge, rebase onto develop, or touch `develop`/`main`.** Never use bare
   `git stash`, because the stash is shared across worktrees.

## ◆ Design nodes

Your first deliverable is `planes/nodes/<NODE-ID>-design.md`: the decision, the options you
rejected and why, the exact file and module mapping, the contracts with their fields, and the
risks.

Commit it, report `Status: DESIGN`, and stop. The orchestrator replies with approval or changes.
Implement only after approval.

## Code standards

- Credo `--strict` stays at zero. `mix cadence.architecture.check` reports 0 on every count.
- Every public module keeps a `@moduledoc`, rewritten if the move changed what it is. No new
  `credo:disable`.
- Console changes follow the UI rules in `CLAUDE.md` in full.

## The gate (run it before your final commit, and read every exit code)

```
cd <wt> && planes/gate backend     # format, compile -W every project, credo, architecture/extension checks, test files compile
cd <wt> && planes/gate frontend    # console: lint, fmt, typecheck, structure, tools, touched projects' vitest
cd <wt> && planes/gate all
```

The gate must be green when you finish. If you can't make it green within scope, commit what you
have, write a BLOCKED report and stop. `planes/BASELINE.md` lists what was already red at the
base.

## Git

- Make small logical commits titled `[<NODE-ID>] <imperative summary>`. Commit each move
  separately from the fixes that follow it, so the orchestrator can replay the move.
- `git commit --no-verify` is fine: the gate replaces the hook. If a command fails with
  "CADENCE_ADMIN_EMAIL and CADENCE_ADMIN_PASSWORD must be set together", run it under
  `mise exec --` or prefix it with `env -u CADENCE_ADMIN_EMAIL -u CADENCE_ADMIN_DISPLAY_NAME`.
- Never run two `mix test` processes in one worktree at once.
- No `Co-Authored-By` or "Generated with" lines.
- Don't merge anything. The orchestrator merges `planes/<NODE-ID>`.

## Finishing: the node report

Write `planes/nodes/<NODE-ID>.md` and make it your last commit:

```
# <NODE-ID> <title>
Status: DONE | PARTIAL | BLOCKED
## What changed
(bullets; files moved; `git diff --shortstat planes/integration...HEAD`)
## Findings fixed
(one line per redesigned dependency; unsealed lines deleted)
## Re-homed files
(files moved to a different layer than the DAG said, with the DECISIONS entry)
## Gate
## Targeted tests
## Out-of-scope edits
## Bugs logged
## Decisions logged
## Follow-ups / notes for downstream nodes
```

Your final message to the orchestrator: the status line, the shortstat, and anything it must
decide.

## Ledger formats

`planes/BUGS.md`:
```
## BUG-<NODE-ID>-<n>: <one line>
- Node / area / symptom / suspected cause / files
- Status: open
```

`planes/DECISIONS.md`:
```
## DEC-<NODE-ID>-<n>: <one line>
- Context / options / choice / consequence for downstream nodes
```

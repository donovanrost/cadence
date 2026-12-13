# Agent guide: executing a plane-split node

You are executing one node of [DAG.md](DAG.md) toward the stage 1 end state of
[ADR-025](../docs/decisions/025-three-planes-platform-and-libraries.md). Before changing anything,
read:
- ADR-025, DAG.md (the protocol and your node's section), and the reports of your node's
  dependencies in `planes/nodes/`;
- your node's rows in [MAP.tsv](MAP.tsv): `awk -F'\t' '$5=="<ID>"' planes/MAP.tsv`;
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

1. **Stay in scope.** Your scope is your node's section plus its MAP rows.
   - A row's target layer is a draft. If a file belongs in a different layer, move it there and log
     a `DECISIONS.md` entry.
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
3. **Fix wrong-way dependencies properly.** You own the baseline entries tagged with your node ID,
   and you must remove all of them. A fix redesigns the dependency:
   - move the decision to the layer that owns it;
   - expose a `Contracts.*` type or a top-module function;
   - have control pass the value down in a spec;
   - or, for pure code, use the library.

   Never add a wrapper, `defdelegate`, compatibility alias or new baseline entry. If a fix needs a
   design choice the brief doesn't settle, log it in `DECISIONS.md`. If it would change another
   node's scope, stop with a PARTIAL report.

   Two more duties that the checker (`mix cadence.architecture.check`) enforces or reports:
   - **Seal what you finish.** When your node leaves a feature in its final shape (top module plus
     `Contracts.*`, no outside reference to its internals), add `Layer.Feature` (for example
     `Control.Commanding`) to `planes/sealed_features.txt`. Sealed features are held to ADR-025 §4;
     Z1 widens the rule to every feature.
   - **Leave no MAP disagreement.** The summary's "namespace disagrees with MAP" count must be zero
     for your node's rows when you finish. If you re-home a file, edit its `target_layer` in
     `planes/MAP.tsv` as well as logging the decision.
   - A schema module (`use Ecto.Schema`) is internal to its feature: another feature may not
     reference it (Reads reading is the one exception). This has no baseline; fix it when it shows.
   - **Never trade a SQL join for Elixir-side merging to satisfy a rule.** If a query that serves a
     screen needs several features' tables, it belongs in `Cadence.Reads`, which may join any
     schema. Keep it to one statement where the old code had one (DEC-ORCH-8; the user cares about
     cost per request).
   - Fixing a baselined edge: delete its line from `planes/wrong_way_baseline.tsv`, or run
     `mix workspace.run -t cadence.architecture.check -p cadence --env-var MIX_ENV=test -- --prune-baseline`.
     Never add a line.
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

- Credo `--strict` stays at zero. `mix cadence.architecture.check` reports 0 new edges, and your
  baseline entries are gone.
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
## Wrong-way edges fixed
(count removed from the baseline; one line per redesigned dependency)
## Re-homed rows
(files moved to a different layer than MAP.tsv said, with the DECISIONS entry)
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

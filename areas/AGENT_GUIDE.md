# Agent guide: executing an area-split node

You are executing one node of [DAG.md](DAG.md) toward the end state of
[ADR-025](../docs/decisions/025-three-planes-platform-and-libraries.md) as amended by
[ADR-026](../docs/decisions/026-product-areas.md): the code organised by **product area**, with the
planes as **roles** inside each area.

Before changing anything, read:
- **ADR-026 in full.** ADR-025 §3–6 too, because its rules still hold until your node changes them.
- **DAG.md:** the protocol and your node's section.
- **The reports of your node's dependencies** in `areas/nodes/`.
- **`areas/DECISIONS.md`**, because earlier nodes may have re-homed files you touch.
- **The research files your node names** in `areas/research/`. They hold the investigation behind
  ADR-026, with `path:line` references taken at develop 640fb087c. Lines drift, so re-check before
  relying on one.
- **The repo's `CLAUDE.md`** and the ground rules in `docs/TEAM.md`.
- **If your node touches `frontend/`:** `frontend/AGENTS.md` and
  `frontend/apps/console/ARCHITECTURE.md`.

## Your worktree

The orchestrator gives you an absolute worktree path, already set up:
- branch `areas/<NODE-ID>`, cut from `areas/integration`;
- `mise trust` done, Elixir deps and `_build` present;
- `dev/stack env` written, so your test partition is your own;
- `frontend/node_modules` installed (only if the node may touch the console).

**The shell does not keep `cd` between commands.** Start every Bash command with
`cd <worktree> && ...`. Run tools through `mise exec --`, e.g.
`cd <wt>/apps/cadence_control && mise exec -- mix test test/x_test.exs`.

Edit files only under your worktree path, using absolute paths. Never edit or commit in the
orchestrator's checkout or anyone else's worktree.

## Ground rules

1. **Stay in scope.** Your scope is your node's section.
   - If a file belongs in a different area than the DAG says, put it there, update the area map, and
     log a `DECISIONS.md` entry.
   - If something outside scope must change to keep the gate green, make the smallest change and
     list it under "Out-of-scope edits".
   - Record adjacent problems under "Follow-ups"; don't fix them.
2. **Seams preserve behaviour** (ADR-026 §6).
   - Authorization checks, audit and fact content, API responses, transaction boundaries and error
     results stay identical unless your section says otherwise.
   - A function may change module, name or arity; its callers change with it.
   - Where your section accepts a breaking change (an API shape the console consumes), change the
     console in the same node and run `scripts/gate all`.
3. **Every module move goes through the move tool.**
   - Write the manifest to `areas/scripts/<NODE-ID>/moves.txt`, in the format in
     `scripts/refactor/MOVES.md`, and run `scripts/refactor/move.exs` on it.
   - Commit the manifest, so the orchestrator can replay your moves onto a moved base.
   - Hand-edit only what the tool reports it couldn't do, and note those edits.
   - The tool rewrites every string that spells an old name and can't see names inside encoded terms.
     After the run, grep your diff for changed string literals (a deliberate old prefix may need
     `planes:keep-name`, see MOVES.md), and re-encode any `term_to_binary` golden by hand.
   - Commit each move separately from the fixes that follow it.
4. **Keep the architecture check at zero, and fix every finding properly.**
   - `mix cadence.architecture.check` (MIX_ENV=test, from `apps/cadence_web`) must report 0 on every
     blocking count, with no baseline.
   - From AM1 on, it also prints **area findings**: cross-area edges against ADR-026 §2, role edges,
     area cycles and unmapped features. These are informational until the DAG makes them blocking.
     Your node must not **add** area findings, and should remove the ones its scope owns. Report the
     before and after counts.
   - **Unmapped features are blocking from AM1 on.** A new feature gets an area-map entry in the same
     commit.
   - A fix redesigns the dependency, using one of:
     - move the decision to the owning area or role;
     - expose a `Contracts.*` type or a top-module function;
     - have orchestration pass the value down in a spec;
     - **register a behaviour** that the downstream area implements and the composition root wires
       (ADR-026 §2).
   - Never add a wrapper, `defdelegate`, facade or compatibility alias.
   - If a fix needs a design choice your section doesn't settle, log it in `DECISIONS.md`. If it would
     change another node's scope, stop with a PARTIAL report.
   - **Never trade a SQL join for Elixir-side merging** to satisfy a rule. Keep one statement where
     the old code had one (DEC-ORCH-8; the user cares about cost per request).
5. **Delete, don't port.** Facades and aliases are removed, and their callers point at the real
   module. Before deleting any module, search the whole worktree (`apps`, `packages`, `config`,
   `dev`, `scripts`, `frontend`, `.github`, `docs`) for:
   - its full name, its last segment and its string form;
   - `Module.concat`, `apply/3`, and registry or config registrations.
6. **Tests.**
   - Run the gate plus the test files for everything you moved or changed. An extraction node (E*)
     runs the full suite of every app it created or shrank.
   - Never run a whole layer's suite otherwise: full suites run at milestones.
   - Before a run touching more than about 20 test files, check Postgres headroom with
     `psql -h localhost -d postgres -Atc "select count(*) from pg_stat_activity"`, and wait if it is
     above about 70.
   - Never run two `mix test` processes in one worktree at once.
   - A moved test asserts exactly what it asserted before; only names change.
   - Never delete, weaken or skip a test to make it pass.
7. **Bugs are allowed; undocumented bugs are not.** If a targeted test fails and the fix is not
   obvious and in scope, log it in `areas/BUGS.md` and move on. A failure caused by your change is
   not such a bug: fix it.
8. **Migrations.**
   - Only nodes whose section says so add migrations, in the owning layer's
     `apps/cadence_platform/priv/repo/<layer>/migrations/` (all baselines live in Platform until the DB node).
   - Versions come from your node's range in DAG.md (`2026121700NN` plus a two-digit counter, where NN
     is the node's number). Never take a version outside your range.
   - Baselines are regenerated only by the DB node.
9. **Never push, merge, rebase onto develop, or touch `develop`/`main`.** Never use bare
   `git stash`, because the stash is shared across worktrees.

## ◆ Design nodes

Your first deliverable is `areas/nodes/<NODE-ID>-design.md`. It covers:
- the decision, and the options you rejected and why;
- the exact file and module mapping;
- the contracts and behaviours, with their callbacks and fields;
- how behaviour stays identical (transactions, errors, ordering);
- the test plan and the risks;
- whether the node should be split, and where.

Commit it, report `Status: DESIGN`, and stop. The orchestrator replies with approval or changes.
Implement only after approval.

## Code standards

- `mix credo --strict` stays at zero.
- Every public module keeps a `@moduledoc`, rewritten if the change altered what the module is.
- No new `credo:disable`. No file over the size limits the checker reports.
- Console changes follow the UI rules in `CLAUDE.md` in full.

## The gate (run it before your final commit, and read every exit code)

```
cd <wt> && GATE_BASE=areas/integration scripts/gate backend
cd <wt> && GATE_BASE=areas/integration scripts/gate all      # if you touched frontend/ or an API the console decodes
```

Reading credo: the `todo(authz)` design notes are always listed and never fail the step. If credo exits
non-zero, some other finding is the cause (often "nested modules could be aliased" in a test you
wrote). Find it and fix it.

The gate must be green when you finish. If you can't make it green within scope, commit what you
have, write a BLOCKED report and stop. `areas/BASELINE.md` records the state of the base.

## Git

- Make small logical commits titled `[<NODE-ID>] <imperative summary>`.
- `git commit --no-verify` is fine: the gate replaces the hook.
- If a command fails with "CADENCE_ADMIN_EMAIL and CADENCE_ADMIN_PASSWORD must be set together", run
  it under `mise exec --`, or prefix it with
  `env -u CADENCE_ADMIN_EMAIL -u CADENCE_ADMIN_DISPLAY_NAME -u CADENCE_ADMIN_PASSWORD`.
- No `Co-Authored-By` or "Generated with" lines.
- Don't merge anything. The orchestrator merges `areas/<NODE-ID>`.

## Finishing: the node report

Write `areas/nodes/<NODE-ID>.md` and make it your last commit:

```
# <NODE-ID> <title>
Status: DONE | PARTIAL | BLOCKED
## What changed
(bullets; `git diff --shortstat areas/integration...HEAD`)
## Area findings
(before → after counts from the checker's area section; which edges were removed)
## Behaviour
(how you verified behaviour is unchanged; anything deliberately changed and why)
## Gate
## Targeted tests
(the files or suites, with pass counts)
## Out-of-scope edits
## Bugs logged
## Decisions logged
## Follow-ups / notes for downstream nodes
```

Your final message to the orchestrator: the status line, the shortstat, and anything it must decide.

## Ledger formats

`areas/BUGS.md`:
```
## BUG-<NODE-ID>-<n>: <one line>
- Node / area / symptom / suspected cause / files
- Status: open
```

`areas/DECISIONS.md`:
```
## DEC-<NODE-ID>-<n>: <one line>
- Context / options / choice / consequence for downstream nodes
```

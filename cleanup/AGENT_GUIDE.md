# Agent guide: executing a cleanup node

You are executing one node of [DAG.md](DAG.md) toward [PLAN.md](PLAN.md). Before changing anything:

- read both files, your node's section in DAG.md, and the reports of your node's dependencies in
  `cleanup/nodes/`;
- read the repo's `CLAUDE.md` and the ground rules in `docs/TEAM.md`;
- if your node touches `frontend/`, also read `frontend/AGENTS.md` and
  `frontend/apps/console/ARCHITECTURE.md`.

## Your worktree

The orchestrator gives you an absolute worktree path, already set up:
- branch `cleanup/<NODE-ID>`, cut from `cleanup/integration`;
- `mise trust` done, Elixir deps and `_build` present;
- `dev/stack env` written, so your test partition is your own;
- `frontend/node_modules` installed (frontend nodes only).

**The shell does not keep `cd` between commands.** Start every Bash command with
`cd <worktree> && ...`. Run tools through `mise exec --`, for example
`cd <wt>/apps/cadence && mise exec -- mix test test/x_test.exs`. A bare `node` or `mix` may be the
wrong version.

Edit files only under your worktree path, using absolute paths. The orchestrator's checkout is a
different directory; never edit or commit there.

## Ground rules

1. **Stay in scope.** Change only what your node's section lists.
   - If something outside scope must change to keep the gate green, make the smallest change and
     list it under "Out-of-scope edits" in your report.
   - Record adjacent cleanups you notice under "Follow-ups"; don't do them.
2. **Verify before you delete.** The survey behind DAG.md was static and can be wrong. For each
   module, function, file or field you remove, search the whole worktree (`apps`, `packages`,
   `config`, `dev`, `scripts`, `frontend`, `.github`, `docs`) for:
   - the full module name;
   - its last segment, which catches aliases including `alias A.{B, C}`;
   - the function name;
   - the string form (`"Elixir.Foo"`, a `:"..."` atom, a module named in `config/*.exs` or
     `job_handlers.exs`);
   - `Module.concat`, `apply/3`, and behaviour or registry registrations.

   - **Production use** (anything under `lib/`, `config/`, `dev/`, `scripts/`, the console app)
     means it isn't dead: leave it and say so in your report.
   - **Test-only use** means it's dead (DEC-ORCH-1).
     - Delete the module's own tests with it.
     - If another test calls it only to reach live behaviour, rewrite that call against the live
       API.
     - If the module is genuinely a test helper (e.g. a diff used only by assertions), move it to
       that app's `test/support`.
     - If a test asserts only on the dead thing itself (e.g. counting rows in a table nothing
       writes), delete that assertion.

     Never weaken what a test checks about live behaviour.
3. **Mechanical changes use scripts.** For bulk rewrites (codemods, renames, moving many call
   sites), write a script, run it, and commit it under `cleanup/scripts/<NODE-ID>/` so the node
   can be replayed onto a moved base. Use `python3 -I`, `elixir`, or `node`.
4. **Do not run full test suites.** CI runs them at milestones. Run the gate, plus the test files
   you deleted dependents of, moved, wrote or materially changed. Before any run touching more
   than about 20 test files, check Postgres headroom with
   `psql -h localhost -d postgres -Atc "select count(*) from pg_stat_activity"`, and wait if it is
   above about 70.
5. **Bugs are allowed; undocumented bugs are not.** If a targeted test fails and the fix is not
   obvious and in scope, log it in `cleanup/BUGS.md` and move on. Never delete, weaken or skip a
   test to make it pass, unless the test only exercises code your node deletes.
6. **Record design choices.** When the brief leaves something open and you decide it, add an entry
   to `cleanup/DECISIONS.md`. Do the same when you deviate from the brief, with the reason.
7. **Migrations.** If you must change the schema, add a new migration with a timestamp of
   `20261209` plus a 6-digit suffix that is unique in the repo. Note it in your report; the
   orchestrator re-checks version collisions at landing. Never edit the baseline migration.
8. **Never push, merge, rebase onto develop, or touch `develop`/`main`.** Never use bare
   `git stash`, because the stash is shared across worktrees.

## Code standards

- Backend:
  - credo `--strict` stays at zero;
  - `mix cadence.architecture.check` reports 0 new edges;
  - every public module keeps a `@moduledoc`;
  - no new `credo:disable`.
- Console: the UI rules in `CLAUDE.md` apply in full.
  - Times and numbers go only through the `@/ui` formatters.
  - Word maps are keyed by the vocabulary's union.
  - One function per endpoint in `features/<area>/api.ts`.
  - No file over 400 lines; split by concern, don't squeeze.
  - Speak flight, not "items/records".
- Prefer deleting to rewriting. When you consolidate, the shared version must be at least as
  correct as the best copy: compare the copies, and keep any edge case one of them handles.

## The gate (run it before your final commit, and read every exit code)

```
cd <wt> && cleanup/gate backend     # Elixir: compile -W every project, format, credo, architecture/extension checks, test files compile
cd <wt> && cleanup/gate frontend    # console: lint, fmt, workspace typecheck, structure, tools, every touched project's vitest
cd <wt> && cleanup/gate all
```

Run the half your node touched, or `all` if you touched both. The gate must be green when you
finish. If you can't make it green within scope, commit what you have, write a BLOCKED report and
stop. Don't hack around it. `cleanup/BASELINE.md` lists what was already red at the base; those
items don't count against you, but a new failure does.

**Targeted tests:** from the owning app, run
`mise exec -- mix test <files>` for each test file you changed or whose subject you touched.
For the console, run `../../node_modules/.bin/vp test --run <files>` from the project, as
frontend/AGENTS.md describes.

## Git

- Make small logical commits titled `[<NODE-ID>] <imperative summary>`.
  - `git commit --no-verify` is fine: the gate replaces the precommit hook. If the sandbox
    denies `--no-verify`, commit through the hook with `mise exec -- git commit ...`.
  - If a check or the hook fails with "CADENCE_ADMIN_EMAIL and CADENCE_ADMIN_PASSWORD must be set
    together", the shell inherited half the admin env. Run the command under `mise exec --`, which
    loads the worktree's `mise.local.toml`, or prefix it with
    `env -u CADENCE_ADMIN_EMAIL -u CADENCE_ADMIN_DISPLAY_NAME`. Then confirm with `git log -1`.
  - Never run two `mix test` processes in one worktree at once; they share the test partition.
  - No `Co-Authored-By` or "Generated with" lines.
- Don't merge anything. The orchestrator merges `cleanup/<NODE-ID>` into `cleanup/integration`.

## Finishing: the node report

Write `cleanup/nodes/<NODE-ID>.md` and make it your last commit:

```
# <NODE-ID> <title>
Status: DONE | PARTIAL | BLOCKED
## What changed
(bullets; lines removed / added: from `git diff --shortstat cleanup/integration...HEAD`)
## Verified not dead (kept)
(anything the brief listed that you found still used, with the reference)
## Gate
(commands run, result)
## Targeted tests
(files, result)
## Out-of-scope edits
## Bugs logged
## Decisions logged
## Follow-ups / notes for downstream nodes
```

- **PARTIAL:** the gate is green but part of the scope wasn't done; list what remains.
- **BLOCKED:** the gate can't be made green; describe the blocker precisely.

Your final message to the orchestrator: the status line, the shortstat, and anything it must
decide. Keep it short; the report holds the detail.

## Ledger formats

`cleanup/BUGS.md`:
```
## BUG-<NODE-ID>-<n>: <one line>
- Node: <NODE-ID> | Area: <tag>
- Symptom / suspected cause / files
- Status: open
```

`cleanup/DECISIONS.md`:
```
## DEC-<NODE-ID>-<n>: <one line>
- Context / options / choice / consequence for downstream nodes
```

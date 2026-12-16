# CI: what runs and when

This describes `.github/workflows/*.yml` as they are. When a workflow changes, change this page in
the same PR. Source of truth: `ci.yml` (the `CI` workflow); the other workflows are listed at the end.

## What runs when

| Event | What happens |
| --- | --- |
| PR to `develop` or `main`, **draft** | No CI. `changes` is skipped (`if: ... draft == false`), so every other job is skipped. `ci-ok` still runs and **fails** with "Draft PRs run no CI". `converted_to_draft` cancels a run in progress through the concurrency group. |
| PR, **ready for review** (`opened`, `synchronize`, `reopened`, `ready_for_review`) | `changes` reads the changed paths; each job runs only if its filter matched (below). A new push cancels the PR's earlier run (`cancel-in-progress` is true for `pull_request`). |
| Push to `develop` or `main` | Every job runs (the filter outputs are forced true). Runs are not cancelled. Only these runs save the caches (below). |
| `workflow_dispatch` on `CI` | Same as a push: every job runs. |

A draft PR with a red `ci-ok` is expected; mark the PR ready for review to run CI (`docs/TEAM.md`).

## `ci-ok`

`ci-ok` is the one check branch protection requires. It `needs` every other job, runs
`if: always()`, and does three things:

1. appends the stale-merge-base warning (from `changes`) to the job summary, if there is one;
2. fails on a draft PR;
3. fails unless every needed job's result is `success` or `skipped`.

A job skipped by the path filter therefore counts as passing; a failed or cancelled job does not.
Adding or removing a job means editing the `needs` list of `ci-ok`, not branch protection.

## Path filters (`changes`)

On a PR, `dorny/paths-filter` (with `some-with-excludes`) sets four outputs. `docs/**` and `**/*.md`
never count toward `code`, `backend`, `frontend` or `scale`, so a docs-only PR runs only
`changes` and `repository-hygiene`.

| Output | True when the PR touches | Gates |
| --- | --- | --- |
| `code` | anything except docs and Markdown | `browser-assets`, `console-e2e`, `js-audit` |
| `backend` | anything except docs, Markdown, `frontend/apps/console/**` and `frontend/packages/apogee-ui/**` | `quality`, `test-core`, `test-web`, `test-packages`, `questdb-integration`, `ingest-journal-off`, `rest-seed-smoke` |
| `frontend` | anything except docs, Markdown and the root-level `apps/`, `packages/`, `config/`, `dev/`, `mix.exs`, `mix.lock` | `frontend-quality` |
| `scale` | the console client and build (`frontend/**`), `.github/**`, the scaled server entry points, the seeds and the simulator fixture (the list is in `ci.yml`) | the `Console fleet-scale budgets` step of `console-e2e` shard 2 |

`changes` also warns when the PR's tested merge base is behind the current base branch (it only warns).

## Jobs

All run on `ubuntu-24.04`. Postgres service containers are `postgres:17` on tmpfs, tuned by
`scripts/ci/tune_postgres.sh` (fsync off; throwaway data).

| Job | Runs | What it checks |
| --- | --- | --- |
| `changes` | always (not drafts) | Merge-base warning and the path filters above. |
| `repository-hygiene` | always (when `changes` succeeded) | `mise.local.toml` is untracked and ignored; on a PR, gitleaks over the PR's commits and no added scanner-allow marker. |
| `quality` | `backend` | Migration versions unique and after the baseline; `compile --warnings-as-errors` for every project (retried once with `--force` to rule out stale-type warnings); dev scripts compile (`scripts/ci/check_dev_scripts.exs`); `mix format.all --check-formatted`; `mix credo --strict`; no new credo suppressions (PR only, `scripts/ci/credo_suppressions.sh`); `workspace.check`; `cadence.extensions.check`; `cadence.architecture.check`; `hex.audit` for every project. Each check runs even if an earlier one failed. |
| `test-core` | `backend` | One step per area app (`mix test --partitions 2` in `apps/cadence_<area>`, each on its own database `cadence_test_<app>_<partition>`), then the root `apps/cadence`; matrix partitions 1 and 2. Every step runs even if an earlier one failed, so one run reports every failing app. Selective CI by area is deferred (DEC-CI-1). |
| `test-web` | `backend` | `apps/cadence_web`: `mix test --partitions 2`, matrix partitions 1 and 2. `:browser` and `:browser_smoke` stay excluded. |
| `test-packages` | `backend` | `mix test` in `ccsds`, `xtce`, `sgp4`, `cadence_catalog` and `cadence_simulator`, then `mix test.planes` and `mix test.cluster`. |
| `questdb-integration` | `backend` | Against a real QuestDB: migrations, `mix cadence.questdb.smoke`, and tests tagged `:questdb` (see `docs/ci/questdb-integration.md`). |
| `ingest-journal-off` | `backend` | Tests tagged `:ingest_journal_matrix` with `CADENCE_TEST_INGRESS_JOURNAL=off`. |
| `rest-seed-smoke` | `backend` | Boots the simulator and Phoenix (`MIX_ENV=dev`), seeds a 10-spacecraft Earendil fleet and the QA mission through REST (`dev/seed/earendil.exs`, `dev/seed/qa.exs`), and checks the seed output. |
| `browser-assets` | `code` | Builds the console (`@cadence/console`) once and uploads it as the `browser-assets` artifact (1 day). |
| `console-e2e` | `code` (after `browser-assets`) | Two shards. Each boots its own Postgres, QuestDB, simulator and Phoenix, seeds through REST, and runs the Playwright projects `desktop` and the four `a11y-*` projects. Shard 1 also runs `desktop-serial` alone with one worker; shard 2 runs the `scale` project (fleet-scale budgets) only when `scale` is true. A leak check scans every uploaded file for the run's passwords. Uploads `console-e2e-<shard>` (7 days). |
| `js-audit` | `code` | `pnpm audit --prod --audit-level high` blocks; the all-dependency audit is reported in the job summary only. |
| `frontend-quality` | `frontend` | `pnpm verify` in `frontend/` (the frontend workspace gate). |
| `ci-ok` | always | See above. |

## Caches and setup

- `.github/actions/setup-cadence` installs the BEAM (`setup-beam`, versions from `mise.toml`), xmllint
  and the pnpm workspace (each can be turned off per job), restores the deps and `_build` caches,
  and runs `mix setup --check-locked`.
- Cache keys include the OS, OTP and Elixir versions and the hash of every `mix.lock`; `_build`
  restores fall back to the newest older key, and `scripts/ci/source_index.sh` backdates unchanged
  files so Mix does not recompile them.
- **Only pushes to `develop` or `main` save caches.** `quality` saves deps and the test `_build`;
  `console-e2e` shard 1 saves the dev `_build`; `browser-assets` saves the pnpm store; the
  `playwright-chromium` action saves the Chromium download. PR runs only restore.

## Concurrency

The group is `ci-<PR number>` for a PR, otherwise `ci-<ref>`, so one PR has one live run. Runner slots
are shared and limited, which is why `test-core`, `test-web` and `console-e2e` use two partitions
or shards each (comments in `ci.yml`). `cancel-closed-pr-runs.yml` cancels a closed or merged PR's
unfinished `ci.yml` runs.

## Other workflows

| Workflow | Trigger | What it does |
| --- | --- | --- |
| `cancel-closed-pr-runs.yml` | PR `closed` | Cancels the branch's unfinished `pull_request` runs of `ci.yml`. |
| `scale-tests.yml` | manual (`ref`, `filter`, `repeats`) | Repeats `mix test` with the given filter (default `--only scale`, 3 times; a tag runs in every app under `apps/` that has a test with it, each app on its own test database) on a hosted runner and uploads logs and timings (`scripts/ci/run_scale_tests.py`). |
| `scale-scorecard.yml` | manual (`ref`, `spacecraft`, `shape`, `duration`) | Runs `mix cadence.scale.run` once per fleet size (default 50, 500, 1000; one at a time) on a hosted runner and publishes the scorecard to the job summary and an artifact (`scripts/ci/collect_scale_scorecard.py`). |
| `xmllint-image-check.yml` | PR touching `.github/actions/install-xmllint/**` or this workflow (ready PRs only); manual | Checks the xmllint install action on the stock runner image and on one with no Ubuntu apt sources. Not part of `ci-ok`. |

The scale workflows share the runner pool with CI: dispatch them when the PR queue is short.

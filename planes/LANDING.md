# Landing the plane split

The landing decision is the user's. This file lists what must be true when `planes/integration` lands.

1. **Migrations.** Stage 2 squashes `priv/repo/migrations` into one baseline per layer (versions
   `20261213000001`..`05`). Any migration added on develop after e2f5de614 must be folded into the owning
   layer's baseline (re-run `planes/scripts/DB/` generation with it applied). Re-check migration versions
   against every open PR and develop before merging (migration versions must not collide).
2. **Databases.** Every dev and test database needs `dev/stack reset` once. Test databases are renamed
   `cadence_test_<stack>_<partition>`; old `cadence_test<N>` can be dropped.
3. **Grants are a follow-up (DEC-ORCH-25.4).** No second Repo in stage 2. A read-only Reads role needs a
   `Cadence.Reads.Repo` (second pool, credential, sandbox handling). Revisit with a read replica or a separate
   read database. Until then the Reads-writes checker rule is the only enforcement.
4. **Open branches.** Every in-flight branch touching `apps/cadence` needs rebasing; module names did not
   change in stage 2 but paths did (`planes/scripts/<NODE>/paths.txt` lists each directory move).
5. **CI.** Full suites, CI and browser e2e run once at MS3 (DEC-ORCH-10, -24).

## After DB (2026-12-13)
- `dev/stack reset` (with Docker/QuestDB) and the REST seeds were not run end to end, because Docker was down during DB. Run them once before landing.
- Every existing dev and test database on a machine holds the old single-schema layout, and the new platform baseline refuses it. Drop or reset each slot's databases (`dev/stack reset`, or `dropdb cadence_test<N>`).
- `Reads.SourceTelemetry.PlanTest` (planner index choice on a fresh database) is in BUG-ORCH-1.
- After AD: data tests use `cadence_test_data_<p>`, platform tests `cadence_test_platform_<p>`, the rest `cadence_test_full_<p>`. Old `cadence_test<N>` databases on a developer's machine can be dropped once they work on the landed tree.

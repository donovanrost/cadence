# Notes for the landing PRs

- D4 (commanding security review): boot no longer deletes the legacy `user_bootstrap_admin`. Existing dev databases keep that user and its `bootstrap_env` credential until `dev/stack reset`. Say so in the PR, and tell agents to reset.
- C2 (commanding security review): drops `automation_grants.legacy_issue` (migration 20261209200001), the `automation_grant_legacy` 409 and the `issued_before_two_person_approval` key. The orchestrator checked every removed authz branch: each was reachable only with the flag true, and nothing ever set it. `docs/apogee/ux/decisions.md` (~4156-4165, 4211) keeps the history.
- Migrations added by the cleanup: re-check versions against develop and open PRs at landing (feedback: migration version collisions).
- K2 (mission-model): ADR-016 is only partly updated. §7-8 (surfaces and actions) are retired and the rest carries a "read as history" note. A full rewrite for headless apps (DECISIONS #116) belongs to the mission-model Head.

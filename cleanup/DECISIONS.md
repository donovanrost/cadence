# Decisions made during the cleanup

## DEC-C1-1: Keep Comparison.legacy_baseline/3
- Context: the brief said delete it if it only serves the legacy_activation kind. It does not: it is the default baseline (the active revision) when `Comparison.run/6` gets no `baseline_revision_id:` option. Production passes the option (`reads/mission_model_approvals.ex`), but about 10 tests and `test/support/mission_model_fixtures.ex` rely on the default.
- Choice: kept it. It is not tied to the revision kind. Removing the default means changing those tests; that is a separate cleanup (test-only default).

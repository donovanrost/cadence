# C1b Comparison baseline is explicit
Status: DONE
## What changed
- `Comparison.run/6`: `baseline_revision_id:` is required (no default opts); `legacy_baseline/3` and `baseline_revision/4` deleted; doc updated; unused `ActiveBasis` alias removed.
- `test/support/mission_model_fixtures.ex`: new `active_baseline/3`; `request_model_activation` passes it.
- 7 test files pass the baseline explicitly (the active revision, as the default computed).
- Dropped "legacy activation" comments in `comparison.ex`, `mission_runtime_reconciler.ex`, `configuration_activation_test.exs`.
- Shortstat: see `git diff --shortstat cleanup/integration...HEAD`.
## Verified not dead (kept)
Nothing kept; the three production callers already passed the option.
## Gate
`cleanup/gate backend`: all steps green after fixing an alias-order credo finding in 5 tests (credo --strict exit 0 rerun; format clean).
## Targeted tests
`test/cadence/mission_models`, `configuration_activation_test.exs` and the 20 files using the fixtures: 116 passed.
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
DEC-C1b-1.
## Follow-ups / notes for downstream nodes
Docs under docs/apogee/domain still mention legacy_activation historically; left alone.

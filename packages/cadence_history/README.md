# cadence_history

The deterministic history recipe shared by the aged mission (`dev/aged`, QA node H1) and the scaling
fixtures (P3): a pure model of 30 days of operations from which every history row is derived.

Pure: no Repo, processes, ETS or schemas. Sinks (COPY files, QuestDB lines, `Repo.insert_all`) live with
their callers. A dependency of `cadence_web` in `:dev` and `:test` only.

- `Profile` reads `dev/aged/profile.json` (rates and mixes; its digest is part of a snapshot's key).
- `Hash` makes ids and draws from the profile seed and a row's natural key, so a rebuild writes the same rows.
- `Passes` is the spine: one pass per spacecraft per window, jittered, with an outcome.
- `ContactRows`, `CommandRows`, `AlarmRows`, `Observations` derive every other row from a pass.
- `World.day/3` returns one day of rows keyed by `schema.table`, and the telemetry sample specs.
- `Copy` encodes rows as `COPY` text; `Doc` is the product's `{"value": ...}` document shape.
- `ScalingRecipe` is P3's cheap per-row recipe for the scaling worlds.

## Keeping it truthful

Rows are shaped from the schema baselines and the product's own readers, not by hand-guessing alone:
`test/schema_drift_test.exs` fails when a column the recipe writes disappears or a required column is not
supplied; `dev/aged/invariants.sql` and `invariants_questdb.py` check the loaded history for consistency;
the observation lines are the product's own `ObservationEnvelope` and `ObservationWriter`, so they cannot
drift. What a test cannot catch is a change in what a column *means*: read `docs/how-to/aged-snapshots-and-timing-sweeps.md`
("What the history holds") before changing a vocabulary the recipe writes (lifecycle states, outcomes).

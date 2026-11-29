defmodule Cadence.Repo.Migrations.IndexOperationalEventsForSourceTelemetry do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  # #698: one source's operational observables (a transport's connection state) are read by
  # organization, mission, source and time, newest first. The existing indexes lead with the mission's
  # kind or category and time, so a transport's read scanned every observable event of the mission.
  # Partial: only the live (non-replay) observable events, which is all these reads take; the reads
  # spell the two kinds as literals so the planner can prove the predicate.
  def up do
    # `create_if_not_exists`: this migration first shipped as version 20261130230000 (#1268), which
    # #1274 also took; a database that ran it under that version has the index already.
    create_if_not_exists(
      index(
        :operational_events,
        [
          :organization_id,
          :mission_id,
          :subject_kind,
          :subject_id,
          {:desc, :occurred_at},
          {:desc, :event_id}
        ],
        name: :operational_events_source_subject_idx,
        where:
          "replay_run_id IS NULL AND kind IN ('operational_observable_metric_sampled', 'operational_observable_state_changed')",
        concurrently: true
      )
    )
  end

  def down do
    drop_if_exists(
      index(:operational_events, [],
        name: :operational_events_source_subject_idx,
        concurrently: true
      )
    )
  end
end

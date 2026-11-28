defmodule Cadence.Repo.Migrations.IndexOperationalEventsForRetention do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  # #771: the retention sweep walks one class of kinds at a time, oldest first, across every mission.
  # The existing kind index leads with organization and mission, so it can't start that scan at the
  # old end of a class.
  def up do
    # The settled class keeps the newest event of each contact: its anti-join looks for a newer
    # settled event of the same subject (#771).
    create(
      index(
        :operational_events,
        [:organization_id, :mission_id, :subject_id, :occurred_at, :event_id],
        name: :operational_events_settled_subject_idx,
        where: "kind = 'source_watermark_settled' AND replay_run_id IS NULL",
        concurrently: true
      )
    )

    create(
      index(:operational_events, [:kind, :occurred_at, :event_id],
        name: :operational_events_kind_occurred_at_idx,
        concurrently: true
      )
    )
  end

  def down do
    drop_if_exists(
      index(
        :operational_events,
        [:organization_id, :mission_id, :subject_id, :occurred_at, :event_id],
        name: :operational_events_settled_subject_idx,
        concurrently: true
      )
    )

    drop_if_exists(
      index(:operational_events, [:kind, :occurred_at, :event_id],
        name: :operational_events_kind_occurred_at_idx,
        concurrently: true
      )
    )
  end
end

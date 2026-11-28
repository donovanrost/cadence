defmodule Cadence.Repo.Migrations.IndexOperationalEventsForRetention do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  # #771: the retention sweep walks one class of kinds at a time, oldest first, across every mission.
  # The existing kind index leads with organization and mission, so it can't start that scan at the
  # old end of a class.
  def up do
    create(
      index(:operational_events, [:kind, :occurred_at, :event_id],
        name: :operational_events_kind_occurred_at_idx,
        concurrently: true
      )
    )
  end

  def down do
    drop_if_exists(
      index(:operational_events, [:kind, :occurred_at, :event_id],
        name: :operational_events_kind_occurred_at_idx,
        concurrently: true
      )
    )
  end
end

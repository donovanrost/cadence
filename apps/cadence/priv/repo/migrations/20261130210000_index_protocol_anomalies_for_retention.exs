defmodule Cadence.Repo.Migrations.IndexProtocolAnomaliesForRetention do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  # #1224: the retention sweep deletes the oldest expired anomalies across every mission. The read
  # index (#1211) leads with organization and mission, so it can't start that scan at the old end.
  def up do
    create(
      index(:protocol_anomalies, [:recorded_at, :anomaly_id],
        name: :protocol_anomalies_recorded_at_idx,
        concurrently: true
      )
    )
  end

  def down do
    drop_if_exists(
      index(:protocol_anomalies, [:recorded_at, :anomaly_id],
        name: :protocol_anomalies_recorded_at_idx,
        concurrently: true
      )
    )
  end
end

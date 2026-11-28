defmodule Cadence.Repo.Migrations.IndexProtocolAnomaliesForReads do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  # #1211: the console's protocol-anomaly reads (the newest-first list, the grouped summary and the
  # open refusals) scan one mission's anomalies by recorded_at. The existing indexes serve evidence
  # lookups and kind/endpoint counts, not a window of one mission in time order.
  def up do
    create(
      index(
        :protocol_anomalies,
        [:organization_id, :mission_id, {:desc, :recorded_at}, {:desc, :anomaly_id}],
        name: :protocol_anomalies_mission_recorded_at_idx,
        concurrently: true
      )
    )
  end

  def down do
    drop_if_exists(
      index(
        :protocol_anomalies,
        [:organization_id, :mission_id, {:desc, :recorded_at}, {:desc, :anomaly_id}],
        name: :protocol_anomalies_mission_recorded_at_idx,
        concurrently: true
      )
    )
  end
end

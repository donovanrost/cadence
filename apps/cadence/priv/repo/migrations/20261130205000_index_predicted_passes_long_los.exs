defmodule Cadence.Repo.Migrations.IndexPredictedPassesLongLos do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    create(
      index(:predicted_passes, [:mission_id, :los],
        name: :predicted_passes_mission_long_los_idx,
        where: "los - aos > interval '1 day'",
        concurrently: true
      )
    )
  end
end

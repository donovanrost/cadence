defmodule Cadence.Repo.Migrations.DropApplicationDispatchTables do
  use Ecto.Migration

  # Nothing writes or reads these two tables any more: dispatch decisions are returned in the
  # ingress result and replayed into `replay_dispatch_decisions` / `replay_dispatch_work_items`,
  # never stored here. Work items reference decisions, so they go first.
  def up do
    drop_if_exists(table(:application_dispatch_work_items))
    drop_if_exists(table(:application_dispatch_decisions))
  end

  def down do
    create table(:application_dispatch_decisions, primary_key: false) do
      add(:dispatch_decision_id, :string, primary_key: true)
      add(:packet_id, :string, null: false)
      add(:evidence_id, :string, null: false)
      add(:binding_set_id, :string, null: false)
      add(:binding_set_version, :integer, null: false)
      add(:status, :string, null: false)
      add(:matched_rule_ids, :map, null: false, default: %{"items" => []})
      add(:anomalies, :map, null: false, default: %{"items" => []})
      timestamps(updated_at: false)
    end

    create(index(:application_dispatch_decisions, [:evidence_id]))
    create(unique_index(:application_dispatch_decisions, [:packet_id]))

    create table(:application_dispatch_work_items) do
      add(
        :dispatch_decision_id,
        references(:application_dispatch_decisions,
          column: :dispatch_decision_id,
          type: :string,
          on_delete: :delete_all
        ),
        null: false
      )

      add(:binding_rule_id, :string, null: false)
      add(:handler_key, :string, null: false)
      timestamps(updated_at: false)
    end

    create(index(:application_dispatch_work_items, [:dispatch_decision_id]))
  end
end

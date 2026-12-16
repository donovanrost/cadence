defmodule Cadence.Repo.Migrations.CreateOrganizationAuditEntries do
  @moduledoc """
  The Workspace's own organization audit table (S5b): one row per audit event of an organization,
  built by `Cadence.Reads.OrganizationAudit.Projection` from the domains' records, plus one build
  row per organization saying when its entries were last built. An organization with no build row
  is backfilled by its first read, so the migration needs no data step.
  """
  use Ecto.Migration

  def change do
    create table(:organization_audit_entries, prefix: "reads", primary_key: false) do
      add(:organization_id, :string, null: false, primary_key: true)
      add(:ordinal, :bigint, null: false, primary_key: true)
      add(:entry_id, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
      add(:kind, :string, null: false)
      add(:action, :text, null: false)
      add(:reason, :text)
      add(:actor, :map)
      add(:target, :map)
      add(:mission, :map)
      add(:extra, :binary)
      add(:scope_mission_id, :string)
    end

    create(
      index(:organization_audit_entries, [:organization_id, "at DESC", :ordinal],
        prefix: "reads",
        name: :organization_audit_entries_page_index
      )
    )

    create table(:organization_audit_builds, prefix: "reads", primary_key: false) do
      add(:organization_id, :string, null: false, primary_key: true)
      add(:built_at, :utc_datetime_usec, null: false)
    end
  end
end

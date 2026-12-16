defmodule Cadence.Repo.Migrations.CreateOrganizationAuditEntries do
  @moduledoc """
  The Workspace's own organization audit table (S5b): one row per audit event of an organization,
  built by `Cadence.Workspace.OrganizationAudit.Projection` from the registered sources, plus one build
  row per organization holding the watermark of its last build. An organization with no build row
  is backfilled by its first read, so the migration needs no data step.
  """
  use Ecto.Migration

  def change do
    create table(:organization_audit_entries, prefix: "reads", primary_key: false) do
      add(:organization_id, :string, null: false, primary_key: true, collation: "C")
      add(:entry_key, :text, null: false, primary_key: true, collation: "C")
      add(:entry_id, :text, null: false, collation: "C")
      add(:at, :utc_datetime_usec, null: false)
      add(:kind, :string, null: false)
      add(:action, :text, null: false)
      add(:reason, :text)
      add(:actor, :map)
      add(:target, :map)
      add(:mission, :map)
      add(:extra, :binary)
      add(:scope_mission_id, :string, collation: "C")
      add(:mission_pos, :integer, null: false)
      add(:source_pos, :integer, null: false)
      add(:seq, :integer, null: false)
    end

    create(
      index(
        :organization_audit_entries,
        [:organization_id, "at DESC", :mission_pos, :source_pos, :seq],
        prefix: "reads",
        name: :organization_audit_entries_page_index
      )
    )

    create table(:organization_audit_builds, prefix: "reads", primary_key: false) do
      add(:organization_id, :string, null: false, primary_key: true, collation: "C")
      add(:built_at, :utc_datetime_usec, null: false)
    end
  end
end

defmodule Cadence.Repo.Migrations.DropLegacyIssueFromAutomationGrants do
  use Ecto.Migration

  # The flag marked grants issued before two-person approval (#283). Nothing ever set it, so it
  # was false on every row.
  def up do
    alter table(:automation_grants) do
      remove(:legacy_issue)
    end
  end

  def down do
    alter table(:automation_grants) do
      add(:legacy_issue, :boolean, null: false, default: false)
    end
  end
end

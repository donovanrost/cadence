defmodule Cadence.Repo.Migrations.ContactRequirementsCurrentVersionAt do
  @moduledoc """
  R103 (QA-2221): the requirements list is sorted by when each requirement's current version was
  made, a column of another table, so a page of 50 sorted every requirement of the mission and paged
  by OFFSET. The time is now stored on the requirement beside `current_version` (written by every
  writer of it) and indexed with the id, which is the keyset the list pages by. Existing rows are
  backfilled from their current version.
  """
  use Ecto.Migration

  def up do
    execute(
      "ALTER TABLE contact_planning.contact_requirements ADD COLUMN current_version_at timestamp without time zone"
    )

    execute("""
    UPDATE contact_planning.contact_requirements r
       SET current_version_at = v.created_at
      FROM contact_planning.contact_requirement_versions v
     WHERE v.organization_id = r.organization_id AND v.mission_id = r.mission_id
       AND v.contact_requirement_id = r.contact_requirement_id AND v.version = r.current_version
    """)

    execute(
      "ALTER TABLE contact_planning.contact_requirements ALTER COLUMN current_version_at SET NOT NULL"
    )

    execute("""
    CREATE INDEX contact_requirements_mission_changed_idx
      ON contact_planning.contact_requirements
      (organization_id, mission_id, current_version_at DESC, contact_requirement_id DESC)
    """)
  end

  def down do
    execute("DROP INDEX contact_planning.contact_requirements_mission_changed_idx")
    execute("ALTER TABLE contact_planning.contact_requirements DROP COLUMN current_version_at")
  end
end

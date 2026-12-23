defmodule Cadence.Repo.Migrations.RevisionEntriesPositionIndex do
  @moduledoc """
  R91 (QA-2106): a revision's entries are read a page at a time by `position`. The `(revision_id)`
  index becomes `(revision_id, position)`, which it is a prefix of, so the page is an index scan
  and the count of a revision's entries is index-only.
  """
  use Ecto.Migration

  def up do
    execute("DROP INDEX fleet.mission_config_revision_entries_revision_id_index")

    execute("""
    CREATE INDEX mission_config_revision_entries_revision_position_idx
      ON fleet.mission_config_revision_entries USING btree (revision_id, position)
    """)
  end

  def down do
    execute("DROP INDEX fleet.mission_config_revision_entries_revision_position_idx")

    execute("""
    CREATE INDEX mission_config_revision_entries_revision_id_index
      ON fleet.mission_config_revision_entries USING btree (revision_id)
    """)
  end
end

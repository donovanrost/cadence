defmodule Cadence.Repo.Migrations.RealizedContactsBindingIndex do
  @moduledoc """
  R83 (QA-4001): the holder of a station listener is the realized contact whose paths use the
  failed pass's provider binding. A `jsonb_path_ops` index on the paths document answers the
  containment of one binding id, so finding the holder reads the contacts of that binding and
  not every active, stopped and completed contact of the mission.
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE INDEX realized_contacts_path_documents_idx ON contacts.realized_contacts
      USING gin (path_documents jsonb_path_ops)
    """)
  end

  def down do
    execute("DROP INDEX contacts.realized_contacts_path_documents_idx")
  end
end

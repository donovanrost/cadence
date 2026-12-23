defmodule Cadence.Repo.Migrations.RealizedContactsToSettleIndex do
  @moduledoc """
  R158 (QA-MS3f01): reconcile's settlement sweep reads the contacts whose settlement is still
  `settling`. Settled contacts are nearly every realized contact of a mission, and every reconcile
  tick scanned them (57,127 rows, 2,615 pages on the aged restore) to find none. A partial index
  on `settling` holds only the contacts still to settle, so the sweep costs what is open, not the
  mission's history. (`unsettled` already has `realized_contacts_unsettled_idx`.)
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE INDEX realized_contacts_to_settle_idx ON contacts.realized_contacts
      (mission_id, realized_contact_id)
      WHERE (metadata -> 'value' -> 'settlement' ->> 'state') = 'settling'
    """)
  end

  def down do
    execute("DROP INDEX contacts.realized_contacts_to_settle_idx")
  end
end

defmodule Cadence.Repo.Migrations.RealizedContactsRealizedAtIndex do
  @moduledoc """
  R60 (QA-CPA01): the mission health sampler reads the realizations of the last day of a mission
  (`Schedule.HealthSample`), by `(mission_id, realized_at)`, not by scanning the mission's every
  realized contact.
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE INDEX realized_contacts_mission_realized_at_idx ON contacts.realized_contacts
      USING btree (mission_id, realized_at)
    """)
  end

  def down do
    execute("DROP INDEX contacts.realized_contacts_mission_realized_at_idx")
  end
end

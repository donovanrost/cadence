defmodule Cadence.Repo.Migrations.ReservationsLastLosIndex do
  @moduledoc """
  R47 (QA-2306): a spacecraft's last LOS is its newest booked reservation that has ended, read as
  one index probe per spacecraft (`ReservationContactSummary`), not as an aggregate over every
  booking the mission has ever ended. The predicate repeats the statement's booked states: the
  planner uses a partial index only when the query repeats it.
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE INDEX provider_reservations_last_los_idx ON contacts.provider_reservations
      USING btree (organization_id, mission_id, spacecraft_id, ends_at DESC)
      WHERE (lifecycle_state IN ('confirmed', 'active', 'completed'))
    """)
  end

  def down do
    execute("DROP INDEX contacts.provider_reservations_last_los_idx")
  end
end

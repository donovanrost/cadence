defmodule Cadence.Repo.Migrations.OffPlanBookingsIndex do
  @moduledoc """
  R45 (QA-2311): the Timeline's off-plan bookings (`OffPlanBookingEvents`) are the newest
  reservations that carry an `off_plan` marker in their metadata. Off-plan bookings are the
  exception, so the partial index holds just them, newest first; the predicate repeats the
  statement's own (the planner uses a partial index only when the query repeats it).
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE INDEX provider_reservations_off_plan_idx ON contacts.provider_reservations
      USING btree (organization_id, mission_id, inserted_at DESC)
      WHERE ((metadata -> 'value') ? 'off_plan')
    """)
  end

  def down do
    execute("DROP INDEX contacts.provider_reservations_off_plan_idx")
  end
end

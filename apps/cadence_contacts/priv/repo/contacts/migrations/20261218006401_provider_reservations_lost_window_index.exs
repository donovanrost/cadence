defmodule Cadence.Repo.Migrations.ProviderReservationsLostWindowIndex do
  @moduledoc """
  R64 (QA-CPB01): the reservation reconciler asks, every cycle and per organization, for the
  reservations in a lost state (`failed`, `canceled`, `rejected`) that have not ended: the repair
  sweep (`ReservationContactRepair`) for any of the three, and the poll
  (`ProviderReservations.list_due_for_reconciliation/2`) for a `failed` one a Cadence check
  recorded. Both read `(organization_id, ends_at)` of those few rows. The mission-wide window index
  holds every reservation, so those reads walked every reservation that has not ended (hundreds,
  whatever their state) and threw all but a handful away.

  A partial index holds only the lost states, so the read touches the rows it returns. Each
  predicate repeats the state list (or a member of it): the planner uses a partial index only when
  the query implies it.
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE INDEX provider_reservations_lost_window_idx ON contacts.provider_reservations
      USING btree (organization_id, ends_at)
      WHERE (lifecycle_state IN ('failed', 'canceled', 'rejected'))
    """)
  end

  def down do
    execute("DROP INDEX contacts.provider_reservations_lost_window_idx")
  end
end

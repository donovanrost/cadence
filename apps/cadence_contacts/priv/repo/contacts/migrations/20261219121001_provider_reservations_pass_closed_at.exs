defmodule Cadence.Repo.Migrations.ProviderReservationsPassClosedAt do
  @moduledoc """
  R121b (QA-MS304): the reservation carries when its pass result closed, so the close-out sweep reads
  the reservations still to close from a partial index instead of anti-joining the whole history
  against the closed results. Written with the result, in one transaction; backfilled from the
  results already closed.
  """
  use Ecto.Migration

  def up do
    execute("ALTER TABLE contacts.provider_reservations ADD COLUMN pass_closed_at timestamp")

    execute("""
    UPDATE contacts.provider_reservations r SET pass_closed_at = p.closed_at
    FROM contacts.contact_pass_results p
    WHERE p.provider_reservation_id = r.provider_reservation_id AND p.closed_at IS NOT NULL
    """)

    execute("""
    CREATE INDEX provider_reservations_unclosed_idx ON contacts.provider_reservations
      (organization_id, ends_at) WHERE pass_closed_at IS NULL
    """)
  end

  def down do
    execute("DROP INDEX contacts.provider_reservations_unclosed_idx")
    execute("ALTER TABLE contacts.provider_reservations DROP COLUMN pass_closed_at")
  end
end

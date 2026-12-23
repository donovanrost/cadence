defmodule Cadence.Repo.Migrations.ProviderReservationsSnapshotIdx do
  @moduledoc """
  R41 (QA-4102): a plan's own bookings are the reservations made from its opportunity snapshots,
  read by snapshot id. Only reservations made from a plan carry one, so the index is partial.
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE INDEX provider_reservations_snapshot_idx ON contacts.provider_reservations
      USING btree (organization_id, mission_id, contact_opportunity_snapshot_id)
      WHERE (contact_opportunity_snapshot_id IS NOT NULL)
    """)
  end

  def down do
    raise "Cadence migrations cannot be rolled back; run dev/stack reset"
  end
end

defmodule Cadence.Contacts.OwnBookingsTest do
  @moduledoc """
  R41 (QA-4102): a plan's own bookings are found by the snapshot ids their reservations were made
  from, not by the reservations in the passes' time span (which was cut at 2,000).
  """
  use Cadence.DataCase, async: false

  import Ecto.Query

  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.Contacts.ContactViews.PassWindows
  alias Cadence.Platform.Repo
  alias Cadence.ProviderChangeFixtures

  setup do
    c = ProviderChangeFixtures.setup_contact()

    {1, _} =
      ProviderReservationRow
      |> where([r], r.provider_reservation_id == ^c.reservation.provider_reservation_id)
      |> Repo.update_all(
        set: [
          contact_requirement_id: "req-own",
          contact_requirement_version: 1,
          contact_plan_id: "plan-own",
          contact_plan_version: 1,
          contact_opportunity_snapshot_id: "snapshot-own"
        ]
      )

    c
  end

  test "the contacts booked from the snapshots, whatever their time, and no others", c do
    scheduled = c.reservation.scheduled_contact_id

    assert PassWindows.contacts_booked_from(c.organization_id, c.mission_id, [
             "snapshot-other",
             "snapshot-own"
           ]) == MapSet.new([scheduled])

    assert PassWindows.contacts_booked_from(c.organization_id, c.mission_id, ["snapshot-other"]) ==
             MapSet.new()

    assert PassWindows.contacts_booked_from(c.organization_id, c.mission_id, []) == MapSet.new()

    assert PassWindows.contacts_booked_from(c.organization_id, "another-mission", ["snapshot-own"]) ==
             MapSet.new()
  end

  test "the read is by the snapshot index: a large set of ids is one statement", c do
    ids = for n <- 1..3_000, do: "snapshot-#{n}"

    assert PassWindows.contacts_booked_from(c.organization_id, c.mission_id, [
             "snapshot-own" | ids
           ]) == MapSet.new([c.reservation.scheduled_contact_id])
  end
end

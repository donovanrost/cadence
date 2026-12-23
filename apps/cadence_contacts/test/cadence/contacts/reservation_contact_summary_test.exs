defmodule Cadence.Contacts.ReservationContactSummaryTest do
  use Cadence.DataCase, async: false

  import Ecto.Query

  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.Contacts.ReservationContactSummary
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.ProviderChangeFixtures

  setup do
    c = ProviderChangeFixtures.setup_contact()
    persist_craft(c, c.reservation.spacecraft_id)
    Map.put(c, :sc, c.reservation.spacecraft_id)
  end

  test "a mission without reservations is not tracked" do
    other = ProviderChangeFixtures.setup_contact()

    Repo.delete_all(from(r in ProviderReservationRow, where: r.mission_id == ^other.mission_id))

    assert %{tracked?: false, passes_next_2h: nil, by_spacecraft: %{}} =
             ReservationContactSummary.contact_summary(
               other.organization_id,
               other.mission_id,
               DateTime.utc_now()
             )
  end

  test "before a confirmed pass: next AOS and a pass in the next 2 h", c do
    now = DateTime.add(c.reservation.starts_at, -3_600)
    summary = ReservationContactSummary.contact_summary(c.organization_id, c.mission_id, now)

    assert summary.tracked?
    assert summary.passes_next_2h == 1

    assert summary.by_spacecraft[c.sc] == %{
             in_contact: false,
             next_aos_at: c.reservation.starts_at,
             last_los_at: nil
           }
  end

  test "after it: last LOS, nothing next", c do
    now = DateTime.add(c.reservation.ends_at, 3_600)
    summary = ReservationContactSummary.contact_summary(c.organization_id, c.mission_id, now)

    assert summary.passes_next_2h == 0
    assert %{next_aos_at: nil, last_los_at: los, in_contact: false} = summary.by_spacecraft[c.sc]
    assert DateTime.compare(los, c.reservation.ends_at) == :eq
  end

  test "during an active pass: in contact; a canceled one never is", c do
    now = DateTime.add(c.reservation.starts_at, 60)
    set_state(c, "active")

    assert ReservationContactSummary.contact_summary(c.organization_id, c.mission_id, now).by_spacecraft[
             c.sc
           ].in_contact

    set_state(c, "canceled")
    summary = ReservationContactSummary.contact_summary(c.organization_id, c.mission_id, now)
    refute Map.get(summary.by_spacecraft, c.sc, %{in_contact: false}).in_contact
  end

  test "the last LOS is the newest booked end however old, from the fleet's active spacecraft",
       c do
    now = DateTime.add(c.reservation.ends_at, 400 * 86_400)
    older = DateTime.add(c.reservation.ends_at, -86_400)

    copy_of(c, "older", %{starts_at: DateTime.add(older, -600), ends_at: older})

    copy_of(c, "canceled", %{
      ends_at: DateTime.add(c.reservation.ends_at, 3_600),
      lifecycle_state: "canceled"
    })

    assert %{last_los_at: los} =
             ReservationContactSummary.contact_summary(c.organization_id, c.mission_id, now).by_spacecraft[
               c.sc
             ]

    assert DateTime.compare(los, c.reservation.ends_at) == :eq
  end

  test "an archived spacecraft has no contact facts of its own", c do
    {:ok, _} =
      SpacecraftStore.archive_spacecraft(c.organization_id, c.mission_id, c.sc, %{
        "kind" => "test"
      })

    now = DateTime.add(c.reservation.ends_at, 3_600)
    summary = ReservationContactSummary.contact_summary(c.organization_id, c.mission_id, now)
    refute Map.has_key?(summary.by_spacecraft, c.sc)
  end

  describe "for_spacecraft/4 (QA-5003)" do
    test "gives the same facts as contact_summary/3 for the ids asked, and only for them", c do
      other = "#{c.sc}-other"
      persist_craft(c, other)
      copy_of(c, "other", %{spacecraft_id: other})

      for now <- [
            DateTime.add(c.reservation.starts_at, -3_600),
            DateTime.add(c.reservation.starts_at, 60),
            DateTime.add(c.reservation.ends_at, 3_600)
          ] do
        set_state(c, "active")
        all = ReservationContactSummary.contact_summary(c.organization_id, c.mission_id, now)

        one =
          ReservationContactSummary.for_spacecraft(c.organization_id, c.mission_id, [c.sc], now)

        assert one.tracked?
        assert Map.keys(one.by_spacecraft) -- [c.sc] == []

        none = %{in_contact: false, next_aos_at: nil, last_los_at: nil}
        expected = Map.get(all.by_spacecraft, c.sc, none)
        got = Map.get(one.by_spacecraft, c.sc, none)
        assert expected == got
      end
    end

    test "mission_contact/3 gives who is in contact and the near passes, nothing per spacecraft",
         c do
      set_state(c, "active")
      during = DateTime.add(c.reservation.starts_at, 60)
      before = DateTime.add(c.reservation.starts_at, -3_600)
      all = ReservationContactSummary.contact_summary(c.organization_id, c.mission_id, during)
      mission = ReservationContactSummary.mission_contact(c.organization_id, c.mission_id, during)

      assert mission.tracked?
      assert mission.passes_next_2h == all.passes_next_2h
      assert mission.in_contact == for({id, %{in_contact: true}} <- all.by_spacecraft, do: id)
      assert [_] = mission.in_contact

      near = ReservationContactSummary.mission_contact(c.organization_id, c.mission_id, before)
      assert near.in_contact == []
      assert near.passes_next_2h == 1

      other = ProviderChangeFixtures.setup_contact()
      Repo.delete_all(from(r in ProviderReservationRow, where: r.mission_id == ^other.mission_id))

      assert %{tracked?: false, passes_next_2h: nil, in_contact: []} =
               ReservationContactSummary.mission_contact(
                 other.organization_id,
                 other.mission_id,
                 during
               )
    end

    test "a canceled reservation is never contact, a mission with none is not tracked", c do
      now = DateTime.add(c.reservation.starts_at, 60)
      set_state(c, "canceled")

      refute ReservationContactSummary.for_spacecraft(
               c.organization_id,
               c.mission_id,
               [c.sc],
               now
             ).by_spacecraft[
               c.sc
             ].in_contact

      other = ProviderChangeFixtures.setup_contact()
      Repo.delete_all(from(r in ProviderReservationRow, where: r.mission_id == ^other.mission_id))

      assert %{tracked?: false, by_spacecraft: %{}} =
               ReservationContactSummary.for_spacecraft(
                 other.organization_id,
                 other.mission_id,
                 [c.sc],
                 now
               )

      assert %{tracked?: false} =
               ReservationContactSummary.for_spacecraft(c.organization_id, c.mission_id, [], now)
    end
  end

  defp persist_craft(c, id) do
    {:ok, _} =
      SpacecraftStore.persist_spacecraft(
        c.organization_id,
        Spacecraft.new(%{spacecraft_id: id, mission_id: c.mission_id, display_name: id})
      )
  end

  defp copy_of(c, label, changes) do
    row = Repo.get!(ProviderReservationRow, c.reservation.provider_reservation_id)

    attrs =
      row
      |> Map.from_struct()
      |> Map.delete(:__meta__)
      |> Map.merge(%{
        provider_reservation_id: "#{label}-#{c.sc}",
        idempotency_key: "#{label}-#{c.sc}",
        provider_contact_ref: nil
      })
      |> Map.merge(changes)

    Repo.insert_all(ProviderReservationRow, [attrs])
  end

  defp set_state(c, state) do
    Repo.update_all(
      from(r in ProviderReservationRow,
        where: r.provider_reservation_id == ^c.reservation.provider_reservation_id
      ),
      set: [lifecycle_state: state]
    )
  end
end

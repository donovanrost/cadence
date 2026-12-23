defmodule Cadence.Contacts.OverlappingContactsTest do
  @moduledoc """
  R40 (QA-2215): `OverlappingContacts.around/4` reads the contacts at the same time as the given
  windows in one statement, not the span between the first and the last window.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Contacts.ContactViews.OverlappingContacts
  alias Cadence.Contacts.Schedule.ContactStore
  alias Cadence.Contacts.Schedule.Contracts.ScheduledContact
  alias Cadence.ProviderChangeFixtures

  @margin 12 * 3600

  setup do
    c = ProviderChangeFixtures.setup_contact()
    # Far from now: the fixture's own contact is booked relative to the clock, and a fixed date
    # drifted into its margin on 2026-12-20 (the window tests then read it too).
    t0 = DateTime.utc_now() |> DateTime.add(90 * 86_400) |> DateTime.truncate(:second)
    Map.put(c, :t0, t0)
  end

  defp contact!(c, id, from_s, to_s, state \\ :scheduled) do
    {:ok, _stored} =
      ContactStore.persist_scheduled(
        ScheduledContact.new(%{
          scheduled_contact_id: id,
          organization_id: c.organization_id,
          mission_id: c.mission_id,
          starts_at: DateTime.add(c.t0, from_s),
          ends_at: to_s && DateTime.add(c.t0, to_s),
          lifecycle_state: state
        })
      )
  end

  defp ids(contacts), do: Enum.map(contacts, & &1.scheduled_contact_id)

  defp around(c, windows) do
    windows =
      for {from_s, to_s} <- windows,
          do: {DateTime.add(c.t0, from_s), to_s && DateTime.add(c.t0, to_s)}

    OverlappingContacts.around(c.organization_id, c.mission_id, windows, @margin)
  end

  test "a contact is read when it overlaps a window, once however many windows it overlaps", c do
    contact!(c, "inside", 100, 400)
    contact!(c, "across", 0, 1_000)
    contact!(c, "before", -1_000, -10)
    contact!(c, "after", 5_000, 6_000)

    assert c |> around([{200, 300}, {250, 350}]) |> ids() == ["across", "inside"]
  end

  test "the gap between two far windows is not read", c do
    contact!(c, "first", 0, 600)
    contact!(c, "between", 20_000, 20_600)
    contact!(c, "last", 40_000, 40_600)

    assert c |> around([{0, 600}, {40_000, 40_600}]) |> ids() == ["first", "last"]
  end

  test "windows touching end to end do not overlap", c do
    contact!(c, "ends-as-it-starts", -600, 0)
    contact!(c, "starts-as-it-ends", 600, 1_200)

    assert around(c, [{0, 600}]) == []
  end

  test "a contact with no end is open from its start, back to the margin", c do
    contact!(c, "open-recent", -3_600, nil)
    contact!(c, "open-long-ago", -(@margin + 3_600), nil)

    assert c |> around([{0, 600}]) |> ids() == ["open-recent"]
  end

  test "a window with no end reaches the margin after its start", c do
    contact!(c, "soon", 3_600, 4_000)
    contact!(c, "much-later", @margin + 3_600, @margin + 4_000)

    assert c |> around([{0, nil}]) |> ids() == ["soon"]
  end

  test "only scheduled and realized contacts, only this mission's", c do
    contact!(c, "live", 100, 400)
    contact!(c, "canceled", 100, 400, :canceled)

    assert c |> around([{0, 600}]) |> ids() == ["live"]

    assert OverlappingContacts.around(
             c.organization_id,
             "another-mission",
             [{c.t0, c.t0}],
             @margin
           ) == []

    assert OverlappingContacts.around(c.organization_id, c.mission_id, [], @margin) == []
  end
end

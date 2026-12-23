defmodule Cadence.Commanding.PassesNextUplinkContactsTest do
  @moduledoc """
  `Passes.next_uplink_contacts/6`: the first commandable contact of each craft, read in start order
  and narrowed to the craft still without one; a read that is not complete is an error, never a
  silently cut answer (#1040).
  """
  use Cadence.DataCase, async: false

  import Cadence.CommandGroupFixtures

  alias Cadence.Contacts.Passes

  setup do
    c = setup!(3)
    now = DateTime.utc_now()
    [a, b, d] = c.spacecraft

    # a: an unconfirmed booking first, then two commandable ones; b: one commandable; d: none.
    commandable_passes!(c.org, c.mission, [{a, DateTime.add(now, 100)}],
      uplink_status: "excluded"
    )

    commandable_passes!(c.org, c.mission, [
      {a, DateTime.add(now, 200)},
      {a, DateTime.add(now, 300)}
    ])

    commandable_passes!(c.org, c.mission, [{b, DateTime.add(now, 150)}])
    Map.merge(c, %{from: now, to: DateTime.add(now, 3_600), a: a, b: b, d: d, now: now})
  end

  defp next(c, ids, pages \\ 40),
    do: Passes.next_uplink_contacts(c.org, c.mission, ids, c.from, c.to, pages)

  test "each craft's first commandable pass, decorated; a craft with none is absent", c do
    assert {:ok, found} = next(c, [c.a, c.b, c.d])
    assert Map.keys(found) |> Enum.sort() == Enum.sort([c.a, c.b])
    assert found[c.a].starts_at == DateTime.add(c.now, 200)
    assert found[c.b].starts_at == DateTime.add(c.now, 150)
    assert %{station: %{}} = found[c.a]
  end

  test "only the named craft are read", c do
    assert {:ok, found} = next(c, [c.b])
    assert Map.keys(found) == [c.b]
    assert {:ok, %{}} = next(c, [])
    assert {:ok, %{}} = next(c, ["nobody"])
  end

  test "the answer does not depend on the page size: every craft is narrowed out once found", c do
    # 520 earlier unconfirmed bookings of d push a's and b's first pass past the first page.
    commandable_passes!(
      c.org,
      c.mission,
      for(i <- 1..520, do: {c.d, DateTime.add(c.now, 10 + div(i, 10))}),
      uplink_status: "excluded"
    )

    assert {:ok, found} = next(c, [c.a, c.b, c.d])
    assert Map.keys(found) |> Enum.sort() == Enum.sort([c.a, c.b])
  end

  test "a read that still lacks a contact after the pages allowed is an error", c do
    commandable_passes!(
      c.org,
      c.mission,
      for(i <- 1..520, do: {c.d, DateTime.add(c.now, 10 + div(i, 10))}),
      uplink_status: "excluded"
    )

    assert {:error, :truncated} = next(c, [c.a, c.b, c.d], 1)
    assert {:ok, _found} = next(c, [c.a, c.b, c.d], 2)
  end
end

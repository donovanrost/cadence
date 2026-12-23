Code.require_file("../../../../dev/seed/earendil_offer_pick.exs", __DIR__)

defmodule CadenceSimulator.DevSeed.EarendilOfferPickTest do
  use ExUnit.Case, async: true

  @overlap %{"with" => %{"starts_at" => "2026-12-20T12:00:00Z"}, "loses" => "this"}

  defp offer(starts_at, extra \\ %{}),
    do: Map.merge(%{"starts_at" => starts_at, "availability" => "available"}, extra)

  test "the earliest available offer with no listener overlap" do
    offers = [
      offer("2026-12-20T12:30:00Z"),
      offer("2026-12-20T12:10:00Z"),
      offer("2026-12-20T12:20:00Z")
    ]

    assert EarendilOfferPick.soonest(offers)["starts_at"] == "2026-12-20T12:10:00Z"
  end

  test "an offer that overlaps another pass on its listener is skipped, however early" do
    offers = [
      offer("2026-12-20T12:05:00Z", %{"listener_overlap" => @overlap}),
      offer("2026-12-20T12:40:00Z")
    ]

    assert EarendilOfferPick.soonest(offers)["starts_at"] == "2026-12-20T12:40:00Z"
  end

  test "an unavailable offer is skipped" do
    offers = [offer("2026-12-20T12:05:00Z", %{"availability" => "unavailable"})]

    assert EarendilOfferPick.soonest(offers) == nil
  end

  test "no offers, or only overlapping ones, pick nothing" do
    assert EarendilOfferPick.soonest([]) == nil

    assert EarendilOfferPick.soonest([
             offer("2026-12-20T12:05:00Z", %{"listener_overlap" => @overlap})
           ]) == nil
  end

  describe "first_usable/3 (BUG-MS3b-1: no uplink offer in the first 24 hours)" do
    @from ~U[2026-12-21 03:40:00Z]

    # The craft's first uplink-capable offer is 42 h after `@from`: nothing in the first day, one in
    # the second window. A window that holds the offer answers it; the others, none.
    defp craft_500 do
      first = DateTime.add(@from, 42 * 3600, :second)

      fn acc, from, to ->
        send(self(), {:searched, DateTime.diff(to, @from, :hour)})

        in_window? = not DateTime.before?(first, from) and DateTime.before?(first, to)
        {acc + 1, if(in_window?, do: [offer(DateTime.to_iso8601(first))], else: [])}
      end
    end

    test "the old single 24 h window finds no offer for this craft (the failing case)" do
      {_acc, offers} = craft_500().(0, @from, DateTime.add(@from, 24 * 3600, :second))
      assert EarendilOfferPick.soonest(offers) == nil
    end

    test "the first day finds nothing, the second day's window finds it" do
      assert {2, %{"starts_at" => "2026-12-22T21:40:00Z"}} =
               EarendilOfferPick.first_usable(0, @from, craft_500())

      assert_received {:searched, 24}
      assert_received {:searched, 48}
      refute_received {:searched, 72}
    end

    test "an offer in the first window ends the search there" do
      search = fn acc, _from, _to -> {acc + 1, [offer("2026-12-21T05:00:00Z")]} end

      assert {1, %{"starts_at" => "2026-12-21T05:00:00Z"}} =
               EarendilOfferPick.first_usable(0, @from, search)
    end

    test "no offer in 6 days is nil, and every window was searched" do
      assert {6, nil} =
               EarendilOfferPick.first_usable(0, @from, fn acc, _f, _t -> {acc + 1, []} end)
    end

    test "the windows are consecutive days, none longer than the product's 7 day search or its reach" do
      windows = EarendilOfferPick.windows(@from)
      assert length(windows) == 6
      assert {@from, ~U[2026-12-22 03:40:00Z]} = hd(windows)

      windows
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.each(fn [{_, to}, {from, _}] -> assert to == from end)

      {_, last_to} = List.last(windows)
      assert DateTime.diff(last_to, @from, :day) <= 7
    end
  end
end

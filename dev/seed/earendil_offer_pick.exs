defmodule EarendilOfferPick do
  @moduledoc """
  Which booking offer a seed fixture takes (BUG-R126-2). Pure, so it is tested
  (`apps/cadence_simulator/test/dev_seed/earendil_offer_pick_test.exs`).

  An offer is usable when it is `available` and carries no `listener_overlap`. A station listener
  takes one connection at a time, so a pass that overlaps another on the same listener loses its
  start (the first packets are refused until the other connection closes): its first alarm comes
  seconds to minutes late instead of at AOS. The product reports that on every offer
  (`listener_overlap`, docs/apogee/api/contacts.md); the simulator's values themselves cross the
  limits at AOS on every spacecraft, so the overlap is the whole difference between craft.
  """

  @doc "The offer's usable state: available, and no listener overlap."
  def usable?(offer),
    do: offer["availability"] == "available" and is_nil(offer["listener_overlap"])

  @doc "The earliest usable offer, or nil."
  def soonest(offers) do
    offers
    |> Enum.filter(&usable?/1)
    |> Enum.min_by(& &1["starts_at"], fn -> nil end)
  end

  # A fixture searches consecutive one-day windows, not one long one. A craft's uplink-capable
  # passes are sparse (most of its passes are over stations with no uplink route: BUG-MS3b-1 saw
  # none for 42 h, and the orbit epoch is the UTC date, so the gap depends on the time of day), and
  # the product's search stops at about ten predicted passes (`truncated: true`: a 72 h search
  # returned the same single offer as a 7 day one). A day is under that cap. The product refuses a
  # search that ends more than 14 days ahead, and `GET /passes` reads 7 days at most, so a fixture
  # that books and then lists the pass stops at 6 days.
  @window_hours 24
  @window_count 6

  @doc "The consecutive one-day windows `{from, to}` a fixture searches, starting at `from`."
  def windows(%DateTime{} = from) do
    Enum.map(0..(@window_count - 1), fn day ->
      start = DateTime.add(from, day * @window_hours * 3600, :second)
      {start, DateTime.add(start, @window_hours * 3600, :second)}
    end)
  end

  @doc """
  The earliest usable offer over the consecutive windows of `from`, or nil. `search` is called as
  `search.(acc, from, to)` and returns `{acc, offers}` (the accumulator carries the REST client);
  the first window with a usable offer ends the search. Returns `{acc, offer | nil}`.
  """
  def first_usable(acc, %DateTime{} = from, search) do
    from
    |> windows()
    |> Enum.reduce_while({acc, nil}, fn {from, to}, {acc, nil} ->
      {acc, offers} = search.(acc, from, to)

      case soonest(offers) do
        nil -> {:cont, {acc, nil}}
        offer -> {:halt, {acc, offer}}
      end
    end)
  end
end

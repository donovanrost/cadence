Code.require_file("earendil_offer_pick.exs", __DIR__)

defmodule EarendilAlarmFixture do
  @moduledoc """
  The reference shape's one telemetry pass (BUG-R120-1), made through the public REST routes as the
  admin: a downlink booking, for the spacecraft whose next pass begins soonest, clipped to the first
  100 seconds of the pass. The provider simulator streams telemetry while a booked pass is active
  (one pass per spacecraft every 5,820 s, so without this booking an alarm appears by timing alone);
  its generated values swing across the catalog's limits, so the monitoring plan raises alarms on
  that spacecraft within seconds and clears the ones whose values swing back: the strict crawl then
  has an active alarm and an alarm history to read.

  The pass is short on purpose, and the seed waits for it to end: a spacecraft that is still
  streaming pushes live refetches into every page load (QA-12501), so the crawl reads the craft at
  rest, with its alarms and episodes left as the stream ended. The command fixture's spacecraft is
  left out, so its pass list and group stay as they were. Idempotent: a pass for any other
  spacecraft is the fixture already.
  """

  import EarendilRestClient, only: [request!: 3, request!: 4]

  # The booking window searched: far enough ahead for the booking to land, near enough that the
  # telemetry starts while the seed and the crawl's preparation are still running.
  @from_s 15
  # The first window; a second, longer one only if it holds no pass at all (a reset then waits for
  # the pass, so the short one comes first).
  @to_s [1_200, 3_600]
  # A pass this close is good enough: stop scanning.
  @soon_s 60
  # The booked part of the pass: long enough for the values to cross a limit and come back (the
  # simulator's waves have a 126 s period), short enough that a reset waits for it.
  @pass_s 100
  # The first alarm follows the pass's AOS within seconds; the seed waits for the end of the pass.
  @settle_s 5
  # `stream/4`: a pass that is still running while a strict crawl reads the craft (QA-12501).
  # Long enough for the crawl's setup and its visits; the booking returns at the craft's first alarm.
  @stream_pass_s 300
  # The first alarm follows the pass's AOS by seconds; give it this long after AOS.
  @stream_alarm_wait_s 120

  def seed(client, mission_id, count, command_craft) do
    base = "/missions/#{mission_id}"
    {client, passes} = request!(client, :get, base <> "/passes?limit=20")

    case Enum.find(passes["passes"], &(&1["spacecraft_id"] != command_craft)) do
      %{"spacecraft_id" => existing} ->
        IO.puts("  telemetry pass for #{existing}: existing")
        client

      nil ->
        book_soonest(client, base, count, command_craft)
    end
  end

  @doc """
  A telemetry pass that is STILL RUNNING when this returns (QA-12501): the same booking as `seed/4`
  (the soonest downlink pass of any spacecraft but the command craft), clipped to #{@stream_pass_s} s,
  returned as soon as the spacecraft has an alarm. `{client, %{spacecraft_id:, starts_at:, ends_at:}}`.
  Each call books another spacecraft's pass (a booked pass is no longer offered), so a crawl that
  wants a craft in contact books its own.
  """
  def stream(client, mission_id, count, command_craft, attempts \\ 3) do
    base = "/missions/#{mission_id}"
    {client, best, clipped, _booking} = book(client, base, count, command_craft, @stream_pass_s)
    ends_at = parse(clipped["ends_at"])
    deadline = DateTime.add(parse(clipped["starts_at"]), @stream_alarm_wait_s)

    case await_craft_alarm(client, base, best["spacecraft_id"], deadline, ends_at) do
      {:ok, client} ->
        {client,
         %{
           spacecraft_id: best["spacecraft_id"],
           starts_at: clipped["starts_at"],
           ends_at: clipped["ends_at"]
         }}

      {:error, reason} when attempts > 1 ->
        # The overlap check is advisory and a provider connection can still be lost: the values of
        # every craft cross a limit at AOS, so a craft with no alarm lost its start. Book another
        # (the booked one is no longer offered).
        IO.puts("  #{reason}; booking another spacecraft's pass")
        stream(client, mission_id, count, command_craft, attempts - 1)

      {:error, reason} ->
        raise(reason)
    end
  end

  defp await_craft_alarm(client, base, spacecraft_id, deadline, ends_at) do
    {client, alarms} =
      request!(client, :get, base <> "/alarms?limit=1&spacecraft_id=#{spacecraft_id}")

    cond do
      alarms["total"] > 0 ->
        {:ok, client}

      DateTime.compare(DateTime.utc_now(), deadline) == :gt ->
        {:error, "no alarm on #{spacecraft_id} by #{DateTime.to_iso8601(deadline)}"}

      DateTime.compare(DateTime.utc_now(), ends_at) == :gt ->
        {:error, "the pass for #{spacecraft_id} ended with no alarm"}

      true ->
        Process.sleep(1_000)
        await_craft_alarm(client, base, spacecraft_id, deadline, ends_at)
    end
  end

  defp book_soonest(client, base, count, command_craft) do
    {client, best, clipped, booking} = book(client, base, count, command_craft, @pass_s)

    IO.puts(
      "  telemetry pass for #{best["spacecraft_id"]} #{clipped["starts_at"]} to " <>
        "#{clipped["ends_at"]}: #{inspect(booking["outcome"])}"
    )

    ends_at = DateTime.add(parse(clipped["ends_at"]), @settle_s)
    await_pass(client, base, best["spacecraft_id"], ends_at)
  end

  # Books the soonest downlink pass of any spacecraft but `command_craft`, clipped to `pass_s`.
  defp book(client, base, count, command_craft, pass_s) do
    now = DateTime.utc_now()
    from = now |> DateTime.add(@from_s, :second) |> DateTime.truncate(:second)
    soon = DateTime.add(now, @soon_s, :second)

    {client, best} =
      Enum.reduce_while(@to_s, {client, nil}, fn to_s, {client, nil} ->
        to = DateTime.add(now, to_s, :second) |> DateTime.truncate(:second)

        case scan(client, base, count, command_craft, {from, to}, soon) do
          {client, nil} -> {:cont, {client, nil}}
          found -> {:halt, found}
        end
      end)

    best || raise("no spacecraft has a bookable downlink pass in the next #{List.last(@to_s)} s")

    # The same pass, asked for again over its first @pass_s seconds: the offer's end is clipped.
    aos = parse(best["starts_at"])

    {client, clipped} =
      soonest_offer(client, base, best["spacecraft_id"], aos, DateTime.add(aos, pass_s))

    clipped || raise("the pass for #{best["spacecraft_id"]} is no longer bookable")

    {client, booking} =
      request!(client, :post, base <> "/single-bookings", %{token: clipped["token"]})

    {client, best, clipped, booking}
  end

  # The soonest downlink offer of any spacecraft but `command_craft` in `{from, to}`; the scan stops
  # at the first one that begins before `soon`.
  defp scan(client, base, count, command_craft, {from, to}, soon) do
    1..count
    |> Stream.map(&spacecraft_id/1)
    |> Stream.reject(&(&1 == command_craft))
    |> Enum.reduce_while({client, nil}, fn spacecraft_id, {client, best} ->
      {client, offer} = soonest_offer(client, base, spacecraft_id, from, to)
      best = earlier(best, offer)

      if best && DateTime.compare(parse(best["starts_at"]), soon) != :gt,
        do: {:halt, {client, best}},
        else: {:cont, {client, best}}
    end)
  end

  # Until the pass has ended and the stream has raised an alarm; a pass that raised none is a failure.
  defp await_pass(client, base, spacecraft_id, ends_at) do
    {client, alarms} = request!(client, :get, base <> "/alarms?limit=1")
    over? = DateTime.compare(DateTime.utc_now(), ends_at) == :gt

    cond do
      over? and alarms["total"] > 0 ->
        IO.puts(
          "  #{alarms["total"]} alarm(s), the first on #{hd(alarms["alarms"])["spacecraft_id"]}"
        )

        client

      over? ->
        raise(
          "the pass for #{spacecraft_id} ended at #{DateTime.to_iso8601(ends_at)} with no alarm"
        )

      true ->
        Process.sleep(2_000)
        await_pass(client, base, spacecraft_id, ends_at)
    end
  end

  defp soonest_offer(client, base, spacecraft_id, from, to) do
    {client, search} =
      request!(client, :post, base <> "/single-bookings/search", %{
        spacecraft_id: spacecraft_id,
        from: DateTime.to_iso8601(from),
        to: DateTime.to_iso8601(to),
        direction: "downlink"
      })

    # An offer that overlaps another pass on its station listener would lose its first packets
    # (BUG-R126-2): the earliest offer without that overlap.
    offer =
      search["offers"]
      |> EarendilOfferPick.soonest()
      |> then(&(&1 && Map.put(&1, "spacecraft_id", spacecraft_id)))

    {client, offer}
  end

  defp earlier(best, nil), do: best
  defp earlier(nil, offer), do: offer

  defp earlier(best, offer),
    do: if(offer["starts_at"] < best["starts_at"], do: offer, else: best)

  defp parse(iso) do
    {:ok, at, _offset} = DateTime.from_iso8601(iso)
    at
  end

  defp spacecraft_id(index),
    do: "spacecraft-earendil-#{index |> Integer.to_string() |> String.pad_leading(3, "0")}"
end

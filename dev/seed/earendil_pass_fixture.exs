Code.require_file("earendil_offer_pick.exs", __DIR__)

defmodule EarendilPassFixture do
  @moduledoc """
  The CI shape's one pass and one command group (QA-1601), made through the public REST routes as
  the admin: a single booking for the one active spacecraft, then a NOOP command group for it.
  Without a pass the preflight holds the group (`no_commandable_contact`, not acknowledgeable), so
  the pass comes first. Both steps are idempotent on re-seed.
  """

  import EarendilRestClient, only: [request!: 3, request!: 4]

  @title "QA crawl command group"
  @operation_id "qa-crawl-command-group"

  def seed(client, mission_id, spacecraft_id) do
    base = "/missions/#{mission_id}"
    client = ensure_pass(client, base, spacecraft_id)
    {client, pass} = await_commandable_pass(client, base, 30)
    ensure_group(client, base, spacecraft_id, pass)
  end

  # The preflight wants a booking the provider confirmed, with its uplink leg, overlapping the
  # release window; the simulator confirms a moment after the booking.
  defp await_commandable_pass(client, base, attempts) do
    {client, passes} = request!(client, :get, passes_path(base))
    pass = List.first(passes["passes"])

    cond do
      is_map(pass) and pass["state"] in ~w(confirmed active) and not blocked?(pass) ->
        {client, pass}

      attempts > 0 ->
        Process.sleep(1_000)
        await_commandable_pass(client, base, attempts - 1)

      true ->
        raise("the booked pass never became commandable: #{inspect(pass)}")
    end
  end

  # `GET /passes` looks one day ahead unless asked; the booked uplink pass can be further out
  # (BUG-MS3b-1), so the read asks for the product's longest window (7 days).
  defp passes_path(base) do
    to =
      DateTime.utc_now() |> DateTime.add(7 * 86_400 - 60, :second) |> DateTime.truncate(:second)

    base <> "/passes?limit=1&to=" <> URI.encode_www_form(DateTime.to_iso8601(to))
  end

  # A confirmed pass whose uplink the provider has not (yet) taken up is no commandable contact.
  defp blocked?(pass), do: get_in(pass, ["uplink_readiness", "state"]) == "blocked"

  defp ensure_pass(client, base, spacecraft_id) do
    {client, passes} = request!(client, :get, passes_path(base))

    if existing = List.first(passes["passes"]) do
      IO.puts("  pass #{existing["id"]}: existing")
      client
    else
      from = DateTime.utc_now() |> DateTime.add(600, :second) |> DateTime.truncate(:second)

      # The craft is the one activated for the fixture; its uplink-capable passes can be a day or
      # more apart, so the search widens until it finds one (BUG-MS3b-1).
      {client, offer} =
        EarendilOfferPick.first_usable(client, from, fn client, from, to ->
          {client, search} =
            request!(client, :post, base <> "/single-bookings/search", %{
              spacecraft_id: spacecraft_id,
              from: DateTime.to_iso8601(from),
              to: DateTime.to_iso8601(to),
              direction: "uplink"
            })

          {client, Enum.filter(search["offers"], & &1["uplink_capable"])}
        end)

      offer ||
        raise("no bookable uplink offer for #{spacecraft_id} in the next 6 days")

      {client, booking} =
        request!(client, :post, base <> "/single-bookings", %{token: offer["token"]})

      IO.puts("  pass for #{spacecraft_id}: #{inspect(get_in(booking, ["pass", "id"]))} booked")
      client
    end
  end

  defp ensure_group(client, base, spacecraft_id, pass) do
    {client, groups} = request!(client, :get, base <> "/command-groups?limit=1")

    if existing = List.first(groups["groups"]) do
      IO.puts("  command group #{existing["id"]}: existing")
      client
    else
      {client, catalog} = request!(client, :get, base <> "/commands")

      noop =
        Enum.find(catalog["commands"], &(&1["name"] == "NOOP" and &1["argument_count"] == 0)) ||
          raise("the catalog has no argument-free NOOP command")

      draft = %{
        title: @title,
        targets: [%{spacecraft_id: spacecraft_id}],
        commands: [%{command_id: noop["id"], argument_values_json: "{}"}],
        not_before: pass["starts_at"],
        expires_at: pass["ends_at"]
      }

      {client, preflight} = request!(client, :post, base <> "/command-groups/preflight", draft)

      holds = for %{"result" => "hold"} = check <- preflight["checks"], do: acknowledge!(check)

      body =
        Map.merge(draft, %{
          preflight_digest: preflight["digest"],
          acknowledged_holds: holds,
          operation_id: @operation_id
        })

      {client, created} = request!(client, :post, base <> "/command-groups", body)
      IO.puts("  command group #{created["id"]}: created")
      client
    end
  end

  defp acknowledge!(%{"ackable" => true} = check),
    do: %{key: check["key"], hold_basis: check["hold_basis"], note: "QA crawl fixture"}

  defp acknowledge!(check),
    do:
      raise(
        "command group preflight holds on #{check["key"]}, not acknowledgeable: #{inspect(check)}"
      )
end

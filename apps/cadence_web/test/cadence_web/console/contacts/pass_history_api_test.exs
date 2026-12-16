defmodule CadenceWeb.Console.Contacts.PassHistoryAPITest do
  use CadenceWeb.ConnCase, async: true

  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.Contacts.Schedule
  alias Cadence.Contacts.Schedule.ContactStore
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Platform.Repo
  alias Cadence.ProviderChangeFixtures
  alias CadenceWeb.TestFixtures

  @from ~U[2026-11-16 00:00:00.000000Z]
  @to ~U[2026-11-23 00:00:00.000000Z]

  setup do
    fixture = ProviderChangeFixtures.setup_contact(%{}, starts_at: @from)
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, fixture.organization, role: :organization_admin)
    base = Repo.get!(ProviderReservationRow, fixture.reservation.provider_reservation_id)

    %{
      user: user,
      fixture: fixture,
      booking: Map.take(base, ProviderReservationRow.__schema__(:fields)),
      path: "/api/v1/missions/#{fixture.mission_id}/passes"
    }
  end

  test "the whole-window buckets match the rows and the exact state filter on every page", c do
    at = DateTime.add(@from, 300)

    bookings =
      for {state, phase, bucket} <- [
            {"requesting", "scheduled", "requesting"},
            {"pending", "scheduled", "requested"},
            {"confirmed", "pass", "in_contact"},
            {"active", "scheduled", "in_contact"},
            {"completed", "closed", "ended"},
            {"rejected", "scheduled", "rejected"},
            {"failed", "pass", "unknown"},
            {"unknown", "scheduled", "unknown"},
            {"canceling", "scheduled", "canceling"},
            {"canceled", "closed", "canceled"},
            {"abandoned_by_archive", "pass", "canceled"}
          ] do
        id = "history-#{state}"
        Repo.insert_all(ProviderReservationRow, [booking(c, id, at, state, phase)])
        {id, bucket}
      end

    manual =
      for {state, metadata, name, bucket} <- [
            {:active, %{}, "active", "in_contact"},
            {:defined, %{}, "defined", "not_started"},
            {:stopped, %{"not_started" => %{}}, "swept", "not_started"},
            {:stopped, %{}, "stopped", "ended"},
            {:completed, %{}, "completed", "ended"}
          ] do
        {hand!(c, name, at, state, metadata), bucket}
      end

    confirmed_id = c.booking.provider_reservation_id
    expected = Map.new([{confirmed_id, "confirmed"} | bookings ++ manual])
    expected_counts = Enum.frequencies(Map.values(expected))
    first = page(c, %{"limit" => 500})["data"]

    assert first["history_counts"] == expected_counts
    assert Map.new(first["passes"], &{&1["id"], &1["history_state"]}) == expected
    assert %{"booked" => 12, "hand_started" => 5, "total" => 17} = first["counts"]

    assert %{"state" => "abandoned_by_archive", "history_state" => "canceled"} =
             Enum.find(first["passes"], &(&1["id"] == "history-abandoned_by_archive"))

    for {bucket, count} <- expected_counts, bucket != "not_started" do
      filters = %{"history_states" => bucket}
      data = page(c, filters)["data"]
      assert length(data["passes"]) == count
      assert Enum.all?(data["passes"], &(&1["history_state"] == bucket))

      assert data["history_counts"] ==
               Map.new(expected_counts, fn {k, _} ->
                 {k, if(k == bucket, do: count, else: 0)}
               end)
    end

    filters = %{"history_states" => "in_contact,confirmed", "limit" => 1}

    expected_rows =
      Enum.filter(first["passes"], &(&1["history_state"] in ["confirmed", "in_contact"]))

    assert length(expected_rows) == 4
    assert {^expected_rows, counts} = all_pages(c, filters)
    assert %{"in_contact" => 3, "confirmed" => 1, "not_started" => 0} = counts

    assert %{"data" => data, "meta" => %{"next_cursor" => cursor}} = page(c, filters)
    assert is_binary(cursor)
    refute Map.has_key?(data, "truncated")

    for change <- [
          %{"history_states" => "in_contact"},
          %{"include" => ""},
          %{"from" => DateTime.to_iso8601(DateTime.add(@from, 1))}
        ] do
      query = filters |> Map.put("cursor", cursor) |> Map.merge(change)
      assert %{"error" => %{"details" => %{"cursor" => _}}} = page(c, query, 422)
    end

    standard_params = %{"view" => nil, "order" => "desc", "cursor" => cursor}
    assert %{"error" => %{"details" => %{"cursor" => _}}} = page(c, standard_params, 422)
  end

  test "which week owns each row is decided by its start before station and spacecraft paging",
       c do
    before = DateTime.add(@from, -60)

    Repo.insert_all(ProviderReservationRow, [
      booking(c, "crosses-monday", before, "active", "pass"),
      booking(c, "next-week", @to, "confirmed", "scheduled"),
      %{booking(c, "different-craft", @from, "active", "pass") | spacecraft_id: "another"}
    ])

    hand!(c, "open-since-last-week", before, :active, %{})

    id = c.booking.provider_reservation_id

    data =
      page(c, %{"spacecraft_id" => c.booking.spacecraft_id, "station" => "station-alpha"})["data"]

    assert [%{"id" => ^id, "history_state" => "confirmed"}] = data["passes"]
    assert %{"total" => 1, "booked" => 1, "hand_started" => 0} = data["counts"]
    assert %{"confirmed" => 1, "in_contact" => 0} = data["history_counts"]

    empty = page(c, %{"states" => "confirmed", "history_states" => "in_contact"})["data"]
    assert empty["passes"] == []
    assert %{"total" => 0} = empty["counts"]
    assert map_size(empty["history_counts"]) == 10
    assert Enum.all?(empty["history_counts"], fn {_key, count} -> count == 0 end)

    assert %{"passes" => passes, "counts" => %{"total" => 2}} = page(c, %{})["data"]
    assert MapSet.new(Enum.map(passes, & &1["id"])) == MapSet.new([id, "different-craft"])

    legacy = page(c, %{"view" => nil})["data"]
    refute Map.has_key?(legacy, "history_counts")
    assert Enum.any?(legacy["passes"], &(&1["id"] == "crosses-monday"))

    for {query, field} <- [
          {%{"history_states" => "not_started"}, "history_states"},
          {%{"view" => nil, "history_states" => "ended"}, "history_states"},
          {%{"order" => "asc"}, "order"}
        ] do
      assert %{"error" => %{"details" => %{^field => _}}} = page(c, query, 422)
    end
  end

  test "a larger window takes the same number of queries for the same first page", c do
    recent = DateTime.add(@to, -600)

    for batch <- Enum.chunk_every(1..1_000, 200) do
      rows =
        for n <- batch do
          booking(c, "old-#{n}", DateTime.add(@from, n), "completed", "closed")
        end

      Repo.insert_all(ProviderReservationRow, rows)
    end

    Repo.insert_all(ProviderReservationRow, [
      booking(c, "newest", recent, "completed", "closed")
    ])

    # Warm the mission's authorization cache before comparing steady-state requests.
    filters = %{"from" => DateTime.to_iso8601(recent), "limit" => 1}
    assert request(c, filters).status == 200

    narrow = request(c, filters)
    wide = request(c, %{"limit" => 1})
    assert %{queries: queries} = narrow.private.cadence_request_cost
    assert %{queries: ^queries} = wide.private.cadence_request_cost
    assert queries in 1..50

    assert %{"passes" => [pass], "history_counts" => %{"ended" => 1}} =
             json_response(narrow, 200)["data"]

    assert %{
             "data" => %{"passes" => [^pass], "history_counts" => %{"ended" => 1_001}},
             "meta" => %{"next_cursor" => cursor}
           } = json_response(wide, 200)

    assert is_binary(cursor)
  end

  defp booking(c, id, at, state, phase) do
    Map.merge(c.booking, %{
      provider_reservation_id: id,
      provider_contact_ref: id,
      scheduled_contact_id: "schedule-#{id}",
      idempotency_key: id,
      starts_at: at,
      ends_at: DateTime.add(at, 600),
      lifecycle_state: state,
      pass_phase: phase
    })
  end

  defp hand!(c, name, at, state, metadata) do
    id = "history-hand-#{name}"

    contact =
      RealizedContact.new(%{
        realized_contact_id: id,
        organization_id: c.fixture.organization_id,
        mission_id: c.fixture.mission_id,
        source_endpoint_refs: [],
        clock_mode: :live,
        realized_at: at
      })

    {:ok, contact} = Schedule.persist_realized_contact(c.fixture.organization_id, contact)
    {:ok, _contact} = ContactStore.update_realized_lifecycle(contact, state, metadata)
    id
  end

  defp all_pages(c, params, acc \\ []) do
    %{
      "data" => %{"passes" => rows, "history_counts" => counts},
      "meta" => %{"next_cursor" => cursor}
    } = page(c, params)

    if cursor do
      {passes, ^counts} = all_pages(c, Map.put(params, "cursor", cursor), acc ++ rows)
      {passes, counts}
    else
      {acc ++ rows, counts}
    end
  end

  defp page(c, params, status \\ 200), do: c |> request(params) |> json_response(status)

  defp request(c, params) do
    defaults = %{
      "from" => DateTime.to_iso8601(@from),
      "to" => DateTime.to_iso8601(@to),
      "view" => "history",
      "include" => "hand_started"
    }

    query = defaults |> Map.merge(params) |> Map.reject(fn {_key, v} -> is_nil(v) end)
    c.user |> TestFixtures.member_conn() |> get(c.path <> "?" <> URI.encode_query(query))
  end
end

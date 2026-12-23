defmodule Cadence.Fleet.SpacecraftFleetPageTest do
  @moduledoc """
  R73 (QA-5001): the fleet's worst-first page, its counts and the layout row, each in one
  statement over the roster, ordered and filtered by the ranks the caller passes.
  """
  use Cadence.DataCase, async: true

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Missions.Contracts.Mission
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.Organizations.Contracts.Organization

  @now ~U[2026-12-19 12:00:00.000000Z]
  @critical 0
  @caution 1
  @stale 2
  @nominal 4

  setup do
    {:ok, org} =
      Organizations.persist_organization(
        Organization.new(%{
          display_name: "Acme",
          slug: "acme-#{System.unique_integer([:positive])}"
        })
      )

    {:ok, mission} =
      Missions.persist_mission(
        Mission.new(%{
          organization_id: org.organization_id,
          slug: "m-#{System.unique_integer([:positive])}",
          display_name: "Mission One"
        })
      )

    c = %{org: org.organization_id, mission: mission.mission_id}

    # name, scid, metadata, profile, rank, violating, fresh
    ids =
      for {name, scid, metadata, profile} <- [
            {"nominal-1", 1, %{}, nil},
            {"never-2", 2, %{}, nil},
            {"crit-3", 3, %{"plane" => 1}, nil},
            {"crit-4", 4, %{"plane" => 2}, nil},
            {"stale-5", 5, %{"plane" => 1}, nil},
            {"caution-6", 6, %{}, nil},
            {"crit-nil", nil, %{}, nil},
            {"crit-7", 7, %{}, "p1"}
          ],
          into: %{} do
        {:ok, craft} =
          SpacecraftStore.persist_spacecraft(
            c.org,
            Spacecraft.new(%{
              mission_id: c.mission,
              display_name: String.upcase(name),
              scid: scid,
              metadata: metadata,
              spacecraft_type_id: profile,
              spacecraft_type_version: profile && 1
            })
          )

        {name, craft.spacecraft_id}
      end

    Map.put(c, :ids, ids)
  end

  defp facts(c, entries, in_contact \\ []) do
    entries =
      for {name, rank, violating} <- entries, do: {Map.fetch!(c.ids, name), rank, violating}

    %{
      ids: Enum.map(entries, &elem(&1, 0)),
      rank: Enum.map(entries, &elem(&1, 1)),
      violating: Enum.map(entries, &elem(&1, 2)),
      fresh: Enum.map(entries, &(elem(&1, 1) in [@critical, @caution, @nominal])),
      received_at: Enum.map(entries, fn _ -> @now end),
      in_contact: Enum.map(in_contact, &Map.fetch!(c.ids, &1))
    }
  end

  # `never-2` has no fact: never heard.
  defp world(c) do
    facts(c, [
      {"nominal-1", @nominal, 0},
      {"crit-3", @critical, 1},
      {"crit-4", @critical, 5},
      {"stale-5", @stale, 0},
      {"caution-6", @caution, 2},
      {"crit-nil", @critical, 1},
      {"crit-7", @critical, 1}
    ])
  end

  defp names(c, rows) do
    by_id = Map.new(c.ids, fn {name, id} -> {id, name} end)
    Enum.map(rows, &Map.fetch!(by_id, &1.spacecraft.spacecraft_id))
  end

  defp page(c, filter \\ [], opts \\ []),
    do:
      Spacecraft.fleet_page(c.org, c.mission, world(c), filter, Keyword.merge([limit: 50], opts))

  test "orders worst first: rank, more violating points, SCID (none last), id", c do
    result = page(c)

    assert names(c, result.rows) ==
             ~w(crit-4 crit-3 crit-7 crit-nil caution-6 stale-5 never-2 nominal-1)

    assert result.next_after == nil
    assert %{total: 8, critical: 4, caution: 1, stale: 1, never_heard: 1, nominal: 1} = result.all
    assert result.matched == result.all
  end

  test "pages with a key that neither repeats nor skips a row that stays", c do
    one = page(c, [], limit: 3)
    assert names(c, one.rows) == ~w(crit-4 crit-3 crit-7)
    assert one.matched.total == 8

    # The first rows change between the pages (crit-3 gets worse and crit-4 leaves the critical
    # ones): the rows after the key come once each, in order.
    changed =
      facts(c, [
        {"nominal-1", @nominal, 0},
        {"crit-3", @critical, 9},
        {"crit-4", @nominal, 0},
        {"stale-5", @stale, 0},
        {"caution-6", @caution, 2},
        {"crit-nil", @critical, 1},
        {"crit-7", @critical, 1}
      ])

    two = Spacecraft.fleet_page(c.org, c.mission, changed, [], limit: 3, after: one.next_after)
    assert names(c, two.rows) == ~w(crit-nil caution-6 stale-5)

    three = Spacecraft.fleet_page(c.org, c.mission, changed, [], limit: 3, after: two.next_after)
    assert names(c, three.rows) == ~w(never-2 nominal-1 crit-4)
    assert three.next_after == nil
  end

  test "the counts survive a page past the end", c do
    last = List.last(page(c).rows)
    key = {@nominal, 0, last.spacecraft.scid, last.spacecraft.spacecraft_id}
    past = Spacecraft.fleet_page(c.org, c.mission, world(c), [], limit: 5, after: key)
    assert past.rows == []
    assert past.matched.total == 8
    assert past.all.critical == 4
  end

  test "filters by rank, plane, profile, text and ids, and matched counts the filter", c do
    assert names(c, page(c, rank_in: [@critical, @stale]).rows) ==
             ~w(crit-4 crit-3 crit-7 crit-nil stale-5)

    plane = page(c, plane: 1)
    assert names(c, plane.rows) == ~w(crit-3 stale-5)
    assert %{total: 2, critical: 1, stale: 1, nominal: 0, never_heard: 0} = plane.matched
    assert plane.all.total == 8

    assert names(c, page(c, profile: "p1").rows) == ["crit-7"]
    assert names(c, page(c, q: " caution ").rows) == ["caution-6"]
    assert names(c, page(c, q: "7").rows) == ["crit-7"]

    picked = page(c, ids: [c.ids["nominal-1"], c.ids["stale-5"], "nobody"])
    assert names(c, picked.rows) == ~w(stale-5 nominal-1)

    empty = page(c, rank_in: [@caution], plane: 2)
    assert empty.rows == []
    assert empty.matched.total == 0
    assert empty.planes == [1, 2]
  end

  test "a contact filter keeps the spacecraft in contact and the counts say how many", c do
    facts = world(c) |> Map.put(:in_contact, [c.ids["crit-3"], c.ids["nominal-1"]])
    result = Spacecraft.fleet_page(c.org, c.mission, facts, [contact: true], limit: 10)
    assert names(c, result.rows) == ~w(crit-3 nominal-1)
    assert result.matched.in_contact == 2
    assert result.all.in_contact == 2
  end

  test "text matches a name's case the way String.downcase does, non-ASCII included", c do
    {:ok, _} =
      SpacecraftStore.persist_spacecraft(
        c.org,
        Spacecraft.new(%{mission_id: c.mission, display_name: "ÉCLAIR Zoë", scid: 20})
      )

    for q <- ["éclair", "ÉCLAIR", "zoë", "ZOË"] do
      assert [%{spacecraft: %{display_name: "ÉCLAIR Zoë"}}] = page(c, q: q).rows,
             "q=#{q} must find the name"
    end
  end

  test "archived spacecraft are not on the page, in the counts or in the layout", c do
    {:ok, _} = SpacecraftStore.archive_spacecraft(c.org, c.mission, c.ids["nominal-1"], %{})
    result = page(c)
    assert result.all.total == 7
    refute "nominal-1" in names(c, result.rows)
    assert length(Spacecraft.fleet_layout(c.org, c.mission)) == 7
  end

  test "fleet_ids is the filtered ids worst first with a truncation flag", c do
    assert {ids, true} =
             Spacecraft.fleet_ids(c.org, c.mission, world(c), [rank_in: [@critical]], 2)

    assert ids == [c.ids["crit-4"], c.ids["crit-3"]]

    assert {[id], false} =
             Spacecraft.fleet_ids(c.org, c.mission, world(c), [rank_in: [@stale]], 2)

    assert id == c.ids["stale-5"]
  end

  test "the layout is one statement that reads the three metadata values and no more", c do
    {:ok, _} =
      SpacecraftStore.persist_spacecraft(
        c.org,
        Spacecraft.new(%{
          mission_id: c.mission,
          display_name: "Placed",
          scid: 30,
          metadata: %{
            "plane" => "3",
            "slot" => 4,
            "orbit" => %{"mean_anomaly_deg" => 12.5, "inclination_deg" => 98},
            "notes" => String.duplicate("x", 5_000)
          }
        })
      )

    statements = :ets.new(:statements, [:bag, :public])
    handler = "r73-layout-#{System.unique_integer()}"

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measurements, %{query: query}, test_pid ->
        # Only this test's own queries: the module is async, and the handler is global.
        if self() == test_pid, do: :ets.insert(statements, {:q, query})
      end,
      self()
    )

    rows = Spacecraft.fleet_layout(c.org, c.mission)
    :telemetry.detach(handler)

    assert length(rows) == 9
    assert length(:ets.lookup(statements, :q)) == 1

    placed = Enum.find(rows, &(&1.display_name == "Placed"))

    assert placed.metadata == %{
             "plane" => "3",
             "slot" => 4,
             "orbit" => %{"mean_anomaly_deg" => 12.5}
           }
  end
end

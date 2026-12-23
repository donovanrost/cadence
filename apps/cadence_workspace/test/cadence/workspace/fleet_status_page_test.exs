defmodule Cadence.Workspace.FleetStatusPageTest do
  @moduledoc """
  R73: `FleetStatus.page/3` (the state judged once, Fleet's statement ordering and counting by it)
  gives the rows, order, counts and cursor walk of `load/3`'s whole roster, worst first.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Platform.JsonDocument
  alias Cadence.Telemetry.Limits.Store.{FleetSummary, LatestStateRow}
  alias Cadence.Workspace.FleetStatus

  @org "org-fleet-page"
  @mission "mission-fleet-page"
  @now ~U[2026-12-19 12:00:00.000000Z]
  @stale_after_s 600
  @limit_states [:green, :yellow_high, :red_high, :blue]

  setup do
    persist_mission_scope(@org, @mission)

    # sc-1..12: critical (2 points), critical (1), caution, stale, nominal, then repeats; sc-13 and
    # 14 never heard; sc-15 has no SCID; plane on every third.
    for n <- 1..15 do
      {:ok, _} =
        SpacecraftStore.persist_spacecraft(
          @org,
          Spacecraft.new(%{
            spacecraft_id: "sc-#{n}",
            organization_id: @org,
            mission_id: @mission,
            display_name: if(n == 4, do: "Éclat #{n}", else: "SC-#{n}"),
            scid: if(n == 15, do: nil, else: 100 - n),
            metadata: if(rem(n, 3) == 0, do: %{"plane" => 7, "slot" => n}, else: %{})
          })
        )
    end

    seed(
      for n <- 1..12, row <- states(n) do
        row
      end
    )

    :ok
  end

  # What each spacecraft's latest limit states say.
  defp states(n) do
    case rem(n, 5) do
      0 -> [state_row(n, "HK.a", "red", 1), state_row(n, "HK.b", "red", 2)]
      1 -> [state_row(n, "HK.a", "red", 1)]
      2 -> [state_row(n, "HK.a", "yellow", 1)]
      3 -> [state_row(n, "HK.a", "green", 30)]
      4 -> [state_row(n, "HK.a", "green", 2)]
    end
  end

  defp state_row(n, point, state, minute) do
    at = DateTime.add(@now, -minute * 60, :second)

    %{
      limit_event_id: "ev-#{n}-#{point}",
      mission_id: @mission,
      organization_id: @org,
      spacecraft_scope_id: "sc-#{n}",
      spacecraft_id: "sc-#{n}",
      point_id: point,
      point_name: point,
      source_sample_type: "telemetry_sample",
      sample_id: "s",
      limit_definition_id: "d",
      limit_definition_version: 1,
      limit_set_name: "d",
      evaluated_value: JsonDocument.wrap_value(minute),
      limit_state: if(state == "green", do: "green", else: "#{state}_high"),
      normalized_state: state,
      violation: state in ["red", "yellow"],
      generation_time: at,
      receipt_time: at,
      provenance: %{},
      inserted_at: at,
      updated_at: at
    }
  end

  defp seed(rows) do
    assert length(@limit_states) == 4
    Repo.query!("SET LOCAL session_replication_role = replica")
    for chunk <- Enum.chunk_every(rows, 500), do: Repo.insert_all(LatestStateRow, chunk)
    FleetSummary.refresh(Repo, @mission, :all)
  end

  @rank %{critical: 0, caution: 1, stale: 2, never_heard: 3, nominal: 4}

  # The whole-roster order and counts, from `load/3`.
  defp whole(opts \\ []) do
    fleet = FleetStatus.load(@org, @mission, now: @now, stale_after_s: @stale_after_s)
    keep = Keyword.get(opts, :keep, fn _row -> true end)

    rows =
      fleet.spacecraft
      |> Enum.filter(keep)
      |> Enum.sort_by(
        &{Map.fetch!(@rank, &1.state), -&1.violating_points, &1.scid || :inf, &1.id}
      )

    {fleet, rows}
  end

  defp page(opts) do
    {:ok, page} =
      FleetStatus.page(@org, @mission, [now: @now, stale_after_s: @stale_after_s] ++ opts)

    page
  end

  defp ids(rows), do: Enum.map(rows, & &1.id)

  test "the first page is the first rows of the whole roster, with its envelope" do
    {fleet, rows} = whole()
    page = page(limit: 6)

    assert ids(page.spacecraft) == rows |> Enum.take(6) |> ids()
    assert page.matched == 15
    assert page.counts == fleet.counts
    assert page.planes == fleet.planes
    assert page.last_received_at == fleet.last_received_at
    assert page.matched_counts.total == 15
    assert page.matched_counts.in_contact == nil
  end

  test "a row is the row load/3 builds" do
    {_fleet, rows} = whole()
    page = page(limit: 15)
    assert Enum.sort_by(page.spacecraft, & &1.id) == Enum.sort_by(rows, & &1.id)
  end

  test "walking the cursor gives every row once, in order" do
    {_fleet, rows} = whole()

    walked =
      Stream.unfold(nil, fn
        :done ->
          nil

        cursor ->
          page = page(limit: 4, cursor: cursor)
          {page.spacecraft, page.next_cursor || :done}
      end)
      |> Enum.flat_map(& &1)

    assert ids(walked) == ids(rows)
  end

  test "a filter keeps the rows and the counts of the rows whole/0 keeps" do
    for {opts, keep} <- [
          {[state: [:critical, :stale]], &(&1.state in [:critical, :stale])},
          {[plane: 7], &(&1.plane == 7)},
          {[state: [:never_heard]], &(&1.state == :never_heard)},
          {[q: "éclat"], &(&1.name == "Éclat 4")},
          {[q: "9"], &(String.contains?(&1.name, "9") or String.starts_with?("#{&1.scid}", "9"))}
        ] do
      {_fleet, rows} = whole(keep: keep)
      page = page([limit: 50] ++ opts)
      assert ids(page.spacecraft) == ids(rows), inspect(opts)
      assert page.matched == length(rows)

      for state <- [:critical, :caution, :stale, :nominal, :never_heard] do
        assert page.matched_counts[state] == Enum.count(rows, &(&1.state == state)), inspect(opts)
      end

      assert page.matched_counts.fresh ==
               Enum.count(rows, &(not is_nil(&1.last_received_at) and not &1.stale))
    end
  end

  test "an invalid cursor is refused" do
    assert {:error, :invalid_cursor} = FleetStatus.page(@org, @mission, limit: 3, cursor: "nope")
  end

  test "ids/4 is the filtered ids worst first" do
    {_fleet, rows} = whole(keep: &(&1.state == :critical))

    assert {ids, false} =
             FleetStatus.ids(
               @org,
               @mission,
               [state: [:critical], now: @now, stale_after_s: @stale_after_s],
               50
             )

    assert ids == ids(rows)
  end

  test "the layout is a row of load/3's shape for every spacecraft, in plane and slot order" do
    {fleet, _rows} = whole()
    layout = FleetStatus.layout(@org, @mission, now: @now, stale_after_s: @stale_after_s)

    fields = [
      :id,
      :name,
      :scid,
      :plane,
      :slot,
      :phase_deg,
      :state,
      :in_contact,
      :last_received_at,
      :worst_point
    ]

    assert Enum.map(layout.spacecraft, &Map.take(&1, fields)) ==
             Enum.map(fleet.spacecraft, &Map.take(&1, fields))

    assert Enum.map(layout.spacecraft, &(&1.profile && &1.profile.id)) ==
             Enum.map(fleet.spacecraft, &(&1.profile && &1.profile.id))
  end
end

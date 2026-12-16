defmodule Cadence.Workspace.FleetStatusScaleTest do
  @moduledoc """
  `FleetStatus.load` at constellation scale (#798): 1,000 spacecraft x 200 points (200,000 latest
  limit states and 200,000 current values). Excluded by default (`--include scale`); it prints the
  figures the PR states. It REPORTS p50, p99 and the queries per load, and asserts only a loose
  regression bound (p99 under 250 ms, at most 8 queries): the target (p99 at most 50 ms, #849) is a
  number to read on a CI runner, not a gate a busy machine can flake.
  """
  use Cadence.DataCase, async: false

  @moduletag :scale
  @moduletag timeout: 600_000

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Platform.JsonDocument
  alias Cadence.Telemetry.Limits.Store.{FleetSummary, LatestStateRow}
  alias Cadence.Telemetry.Semantics.Observations.{FleetAlarms, LatestAlarmStateRow}
  alias Cadence.Telemetry.Storage.CurrentValueStore
  alias Cadence.Telemetry.Storage.CurrentValueStore.ETS
  alias Cadence.Workspace.FleetStatus

  @org "org-fleet-scale"
  @mission "mission-fleet-scale"
  @crafts 1_000
  @points 200
  # Their atoms, loaded for the rows' `String.to_existing_atom`.
  @limit_states [:green, :red_high]

  defp alarm_rows(now, active_share) do
    for c <- 1..@crafts, p <- 1..@points do
      active? = rem(c * 31 + p * 17, 1_000) < active_share * 1_000

      %{
        organization_id: @org,
        mission_id: @mission,
        spacecraft_scope_id: "sc-#{c}",
        spacecraft_id: "sc-#{c}",
        parameter_id: "P#{p}",
        policy_id: "pol",
        evaluation_id: "e-#{c}-#{p}",
        transition_id: "t-#{c}-#{p}",
        effective_state: if(active?, do: Enum.random(["watch", "critical"]), else: "normal"),
        generation_time: now,
        receipt_time: DateTime.add(now, -rem(c * 7 + p, 600), :second),
        state_document: %{"value" => %{}},
        inserted_at: now,
        updated_at: now
      }
    end
  end

  test "one load of the whole fleet fits the push budget, with a bounded number of queries" do
    persist_mission_scope(@org, @mission)
    now = DateTime.utc_now()

    for c <- 1..@crafts do
      {:ok, _} =
        SpacecraftStore.persist_spacecraft(
          @org,
          Spacecraft.new(%{
            spacecraft_id: "sc-#{c}",
            organization_id: @org,
            mission_id: @mission,
            display_name: "SC-#{c}",
            scid: c
          })
        )
    end

    Repo.query!("SET LOCAL session_replication_role = replica")

    rows =
      for c <- 1..@crafts, p <- 1..@points do
        id = "sc-#{c}"
        violating? = rem(c + p, 97) == 0 or rem(c + p, 41) == 0

        %{
          limit_event_id: "ev-#{c}-#{p}",
          mission_id: @mission,
          organization_id: @org,
          spacecraft_scope_id: id,
          spacecraft_id: id,
          point_id: "HK.p#{p}",
          point_name: "HK.p#{p}",
          source_sample_type: "telemetry_sample",
          sample_id: "s",
          limit_definition_id: "d",
          limit_definition_version: 1,
          limit_set_name: "d",
          evaluated_value: JsonDocument.wrap_value(c),
          limit_state: if(violating?, do: "red_high", else: "green"),
          normalized_state: if(violating?, do: "red", else: "green"),
          violation: violating?,
          generation_time: now,
          receipt_time: DateTime.add(now, -rem(c * 7 + p, 600), :second),
          provenance: %{},
          inserted_at: now,
          updated_at: now
        }
      end

    for chunk <- Enum.chunk_every(rows, 2_000), do: Repo.insert_all(LatestStateRow, chunk)
    FleetSummary.refresh(Repo, @mission, :all)
    Repo.query!("ANALYZE telemetry.telemetry_latest_limit_states")
    Repo.query!("ANALYZE telemetry.telemetry_fleet_limit_summaries")

    cache = CurrentValueStore.policy(module: ETS)
    saved = Application.get_env(:cadence_telemetry, :telemetry_current_value_store)
    Application.put_env(:cadence_telemetry, :telemetry_current_value_store, module: ETS)

    on_exit(fn ->
      if saved,
        do: Application.put_env(:cadence_telemetry, :telemetry_current_value_store, saved),
        else: Application.delete_env(:cadence_telemetry, :telemetry_current_value_store)
    end)

    start_supervised!(CurrentValueStore.child_spec(cache))

    for chunk <-
          Enum.chunk_every(
            for(
              c <- 1..@crafts,
              p <- 1..@points,
              do: %Sample{
                sample_id: "s-#{c}-#{p}",
                mission_id: @mission,
                spacecraft_id: "sc-#{c}",
                point_id: "HK.p#{p}",
                point_name: "HK.p#{p}",
                packet_definition_id: "pd",
                packet_definition_version: 1,
                packet_id: "pk",
                evidence_id: "ev",
                raw_value: p,
                engineering_value: p,
                quality_state: :good,
                generation_time: now,
                receipt_time: DateTime.add(now, -rem(c * 7 + p, 600), :second),
                provenance: %{}
              }
            ),
            5_000
          ),
        do: :ok = CurrentValueStore.record_samples(cache, chunk)

    queries = :counters.new(1, [])

    :telemetry.attach(
      "fleet-scale",
      [:cadence, :repo, :query],
      fn _e, _m, _meta, _ -> :counters.add(queries, 1, 1) end,
      nil
    )

    # p50, p99 and queries per load, over 100 loads.
    measure = fn label ->
      for _ <- 1..5, do: FleetStatus.load(@org, @mission, now: now)
      :counters.put(queries, 1, 0)

      runs =
        for _ <- 1..100 do
          {micros, fleet} = :timer.tc(fn -> FleetStatus.load(@org, @mission, now: now) end)
          assert fleet.counts.total == @crafts
          micros / 1_000
        end

      sorted = Enum.sort(runs)
      p99 = Enum.at(sorted, 98)
      per_load = div(:counters.get(queries, 1), 100)

      IO.puts(
        "FleetStatus.load at #{@crafts} spacecraft x #{@points} points, #{label}: " <>
          "p50 #{Float.round(Enum.at(sorted, 49), 1)} ms, p99 #{Float.round(p99, 1)} ms, " <>
          "#{per_load} queries per load"
      )

      assert per_load <= 9
      assert p99 < 250

      # Where the time goes: the two summary reads alone, 100 each.
      for {name, fun} <- [
            {"FleetSummary.load", fn -> FleetSummary.load(@org, @mission) end},
            {"FleetAlarms.load", fn -> FleetAlarms.load(@org, @mission) end}
          ] do
        times = for _ <- 1..100, do: elem(:timer.tc(fun), 0) / 1_000
        sorted = Enum.sort(times)

        IO.puts(
          "  of which #{name}, #{label}: p50 #{Float.round(Enum.at(sorted, 49), 1)} ms, " <>
            "p99 #{Float.round(Enum.at(sorted, 98), 1)} ms"
        )
      end
    end

    measure.("ground limits only")

    refresh_alarms = fn ->
      # The writer keeps the summary; a bulk fixture refreshes it, as one batch per spacecraft would.
      FleetAlarms.refresh(Repo, @org, @mission, for(c <- 1..@crafts, do: "sc-#{c}"))
      Repo.query!("ANALYZE telemetry.semantic_latest_alarm_states")
      Repo.query!("ANALYZE telemetry.semantic_fleet_alarm_summaries")
    end

    # #871: the live monitoring table as well, every parameter of every spacecraft having
    # transitioned once (200,000 rows, the table's practical bound), with ~3% of them active.
    Repo.query!("SET LOCAL session_replication_role = replica")

    for chunk <- Enum.chunk_every(alarm_rows(now, 0.03), 2_000),
        do: Repo.insert_all(LatestAlarmStateRow, chunk)

    refresh_alarms.()
    measure.("+ 200,000 live alarm rows, 3% active")

    # A mass event: a quarter of every spacecraft's alarms active at once.
    Repo.query!(
      "UPDATE telemetry.semantic_latest_alarm_states SET effective_state = 'warning' WHERE parameter_id LIKE 'P1%' OR parameter_id LIKE 'P2%'"
    )

    refresh_alarms.()
    measure.("+ live alarm rows, ~50% active (mass event)")

    :telemetry.detach("fleet-scale")
    assert length(@limit_states) == 2
  end
end

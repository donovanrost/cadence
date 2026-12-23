defmodule Cadence.History.WorldTest do
  use ExUnit.Case, async: true

  alias Cadence.History.{Context, GroupRows, Profile, World}

  @profile Profile.load!(Path.expand("../../../dev/aged/profile.json", __DIR__))
  @anchor ~N[2026-11-18 00:00:00]
  @end_of_history ~N[2026-11-21 05:00:00]

  setup_all do
    profile = Profile.with_days(@profile, 4)
    ctx = Context.fixture(8, @anchor, @end_of_history)
    days = for d <- 0..3, do: World.day(profile, ctx, d)
    %{profile: profile, ctx: ctx, days: days, tables: World.merge(Enum.map(days, & &1.tables))}
  end

  test "the same profile and context give the same rows", %{
    profile: profile,
    ctx: ctx,
    days: [first | _]
  } do
    assert World.day(profile, ctx, 0) == first
  end

  test "another seed gives other ids", %{profile: profile, ctx: ctx, days: [first | _]} do
    other = %{profile | seed: profile.seed + 1}

    refute Enum.map(
             World.day(other, ctx, 0).tables["contacts.scheduled_contacts"],
             & &1.scheduled_contact_id
           ) ==
             Enum.map(first.tables["contacts.scheduled_contacts"], & &1.scheduled_contact_id)
  end

  test "every table's rows share one key set (COPY needs one column list)", %{tables: tables} do
    for {table, [first | rest]} <- tables, row <- rest do
      assert Map.keys(row) == Map.keys(first), "#{table} rows differ in keys"
    end
  end

  test "four passes a day per spacecraft, none past the end of history", %{
    tables: tables,
    ctx: ctx
  } do
    contacts = tables["contacts.scheduled_contacts"]
    assert length(contacts) in (8 * 4 * 3)..(8 * 4 * 4)
    assert Enum.all?(contacts, &(NaiveDateTime.compare(&1.ends_at, ctx.history_end) == :lt))

    assert Enum.frequencies(Enum.map(contacts, & &1.lifecycle_state))
           |> Map.keys()
           |> Enum.all?(&(&1 in ["completed", "expired"]))
  end

  test "a request is released inside a pass of its own spacecraft", %{tables: tables} do
    results = Map.new(tables["contacts.contact_pass_results"], &{&1.realized_contact_id, &1})
    realized = Map.new(tables["contacts.realized_contacts"], &{&1.realized_contact_id, &1})
    requests = Map.new(tables["commanding.command_requests"], &{&1.command_request_id, &1})

    attempts = tables["commanding.command_release_attempts"]
    assert attempts != []

    for a <- attempts do
      result = Map.fetch!(results, a.realized_contact_id)
      assert NaiveDateTime.compare(a.attempted_at, result.actual_aos) in [:gt, :eq]
      assert NaiveDateTime.compare(a.attempted_at, result.actual_los) == :lt
      assert a.source_endpoint_ref in realized[a.realized_contact_id].source_endpoint_refs

      assert NaiveDateTime.compare(requests[a.command_request_id].requested_at, a.attempted_at) ==
               :lt
    end
  end

  test "request, queue entry and attempts agree on the end state", %{tables: tables} do
    queue = Map.new(tables["commanding.command_queue_entries"], &{&1.command_request_id, &1})

    released =
      tables["commanding.command_release_attempts"]
      |> Enum.filter(&(&1.lifecycle_state == "released"))
      |> MapSet.new(& &1.command_request_id)

    for r <- tables["commanding.command_requests"] do
      pair = {r.lifecycle_state, queue[r.command_request_id].lifecycle_state}

      assert pair in [
               {"released", "released"},
               {"queued", "pending"},
               {"canceled", "canceled"},
               {"approval_pending", "pending"}
             ]

      assert r.lifecycle_state == "released" == MapSet.member?(released, r.command_request_id)
    end
  end

  test "an alarm episode is opened by a violating limit event and cleared after it", %{
    tables: tables
  } do
    violations =
      MapSet.new(
        for e <- tables["telemetry.telemetry_limit_events"],
            e.violation,
            do: {e.sample_id, e.generation_time}
      )

    for episode <- tables["telemetry.alarm_episodes"] do
      assert MapSet.member?(violations, {episode.opened_by_ref, episode.opened_at})

      if episode.state == "cleared",
        do: assert(NaiveDateTime.compare(episode.cleared_at, episode.opened_at) == :gt)
    end
  end

  test "the last day holds the residual open set", %{profile: profile, ctx: ctx} do
    groups = GroupRows.groups(profile, ctx, profile.days - 1)
    waiting = Enum.filter(groups, & &1.awaiting?)
    assert length(waiting) == Profile.get(profile, ["commands", "residual", "groups_awaiting_go"])
  end

  test "the newest open_alarms episodes of the last 24 hours stay open, whatever the hour the history ends",
       %{profile: profile} do
    count = Profile.get(profile, ["commands", "residual", "open_alarms"])

    # Just after midnight the last calendar day holds 27 minutes: the open set still has `count`.
    for history_end <- [~N[2026-11-21 00:27:00], ~N[2026-11-21 05:00:00], ~N[2026-11-21 23:59:00]] do
      ctx = Context.fixture(8, @anchor, history_end)

      since = NaiveDateTime.add(history_end, -86_400, :second)

      episodes =
        for d <- 0..3,
            e <- Map.get(World.day(profile, ctx, d).tables, "telemetry.alarm_episodes", []),
            do: e

      in_window = Enum.filter(episodes, &(NaiveDateTime.compare(&1.opened_at, since) != :lt))
      open = Enum.filter(episodes, &(&1.state == "active"))

      assert length(open) == min(count, length(in_window)), "history ends #{history_end}"
      assert open != [], "history ends #{history_end}"
      assert Enum.all?(open, &(NaiveDateTime.compare(&1.opened_at, since) != :lt))
    end
  end

  test "samples sit inside the window; focus craft are denser than bulk craft", %{
    profile: profile
  } do
    ctx = Context.fixture(12, @anchor, @end_of_history)
    samples = Enum.flat_map(0..3, &World.day(profile, ctx, &1).samples)
    per_craft = Enum.frequencies_by(samples, & &1.craft)
    assert per_craft[0] > per_craft[11] * 2
    assert Enum.all?(samples, &(NaiveDateTime.compare(&1.at, ctx.history_end) == :lt))
  end
end

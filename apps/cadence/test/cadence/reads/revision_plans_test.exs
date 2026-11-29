defmodule Cadence.Reads.RevisionPlansTest do
  @moduledoc """
  #1228: one per-revision cache for what a revision's compiled plans yield. A revision's monitoring
  plan is read and decoded once whoever asks (the monitored-parameters summary, the limit bands'
  entries by parameter), views of a revision fill independently, the newest 16 revisions are kept with
  all their views, and a plan not yet visible is answered and not kept.
  """
  use Cadence.DataCase, async: false

  alias Cadence.MonitoringPlanFixtures, as: Fixtures
  alias Cadence.Reads.{MonitoredParameters, RevisionPlans}

  @org "org-revision-plans"
  @temp "/parameters/temperature"

  setup do
    mission = "mission-revision-plans-#{System.unique_integer([:positive])}"
    persist_mission_scope(@org, mission)
    %{mission: mission}
  end

  defp compile(mission, n) do
    plan = Fixtures.compile!(@org, mission, [{"p#{n}", "#{@temp}#{n}", above: n}]).monitoring
    plan.mission_model_revision_id
  end

  # The statements that read the plans table while `fun` runs in this process.
  defp plan_reads(fun) do
    test_pid = self()
    handler = "revision-plans-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler,
        [:cadence, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == test_pid and to_string(metadata[:query]) =~ "mission_model_runtime_plans",
            do: send(test_pid, :plan_read)
        end,
        nil
      )

    result =
      try do
        fun.()
      after
        :telemetry.detach(handler)
      end

    {drain(0), result}
  end

  defp drain(count) do
    receive do
      :plan_read -> drain(count + 1)
    after
      0 -> count
    end
  end

  test "a revision read for its summary and for its entries reads and decodes the plan once", c do
    revision = compile(c.mission, 1)

    {reads, _} =
      plan_reads(fn ->
        assert {:ok, _} =
                 MonitoredParameters.for_spacecraft(@org, c.mission, "sc-1",
                   revision_id: revision
                 )

        :sys.get_state(RevisionPlans)
        RevisionPlans.monitoring(@org, c.mission, [revision])
      end)

    # The summary read the plan (one statement) and kept the entries; the entries read is free.
    assert reads == 1

    {again, %{^revision => %{entries: [_ | _], by_parameter: by_parameter}}} =
      plan_reads(fn -> RevisionPlans.monitoring(@org, c.mission, [revision]) end)

    assert again == 0
    assert map_size(by_parameter) == 1
  end

  test "revisions not kept are read in one statement, however many", c do
    revisions = for n <- 1..4, do: compile(c.mission, n)

    {reads, found} =
      plan_reads(fn -> RevisionPlans.monitoring(@org, c.mission, revisions) end)

    assert reads == 1
    assert found |> Map.keys() |> Enum.sort() == Enum.sort(revisions)

    :sys.get_state(RevisionPlans)
    {warm, _} = plan_reads(fn -> RevisionPlans.monitoring(@org, c.mission, revisions) end)
    assert warm == 0
  end

  test "views of a revision fill independently and live in one row", c do
    revision = compile(c.mission, 1)
    key = {@org, c.mission, revision}

    assert :one ==
             RevisionPlans.view(@org, c.mission, revision, :first, fn -> {:cache, :one} end)

    # The cache writes asynchronously; this call returns after the cast was handled.
    :sys.get_state(RevisionPlans)

    # Built once: a second build function isn't called.
    assert :one ==
             RevisionPlans.view(@org, c.mission, revision, :first, fn -> flunk("rebuilt") end)

    assert :two ==
             RevisionPlans.view(@org, c.mission, revision, :second, fn -> {:cache, :two} end)

    RevisionPlans.monitoring(@org, c.mission, [revision])
    :sys.get_state(RevisionPlans)

    assert [{^key, _at, views}] = :ets.lookup(RevisionPlans, key)
    assert Map.keys(views) |> Enum.sort() == [:first, :monitoring, :second]
    assert :ets.match_object(RevisionPlans, {{@org, c.mission, :_}, :_, :_}) |> length() == 1
  end

  # The bytes one revision's row takes, and the bound set to hold `rows` of them.
  defp bound_to!(c, rows) do
    # Other tests' rows share the table; start empty so the bound is about these.
    :ets.delete_all_objects(RevisionPlans)
    revision = compile(c.mission, 99)
    before = :ets.info(RevisionPlans, :memory)
    word = :erlang.system_info(:wordsize)
    RevisionPlans.monitoring(@org, c.mission, [revision])
    :sys.get_state(RevisionPlans)
    row_bytes = (:ets.info(RevisionPlans, :memory) - before) * :erlang.system_info(:wordsize)

    previous = Application.get_env(:cadence, :revision_plans_max_bytes)

    Application.put_env(
      :cadence,
      :revision_plans_max_bytes,
      before * word + trunc(row_bytes * (rows + 0.5))
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cadence, :revision_plans_max_bytes, previous),
        else: Application.delete_env(:cadence, :revision_plans_max_bytes)
    end)

    revision
  end

  defp keys(c), do: :ets.match_object(RevisionPlans, {{@org, c.mission, :_}, :_, :_})

  test "the cache is bounded by memory: a few rows, never more, all views leaving together", c do
    bound_to!(c, 4)

    for n <- 1..20 do
      revision = compile(c.mission, n)
      RevisionPlans.view(@org, c.mission, revision, :extra, fn -> {:cache, n} end)
      RevisionPlans.monitoring(@org, c.mission, [revision])
      :sys.get_state(RevisionPlans)
    end

    rows = keys(c)
    assert length(rows) in 3..6

    assert :ets.info(RevisionPlans, :memory) * :erlang.system_info(:wordsize) <=
             RevisionPlans.max_bytes()

    # Whatever remains has both its views or none of them.
    for {_key, _at, views} <- rows,
        do: assert(Map.keys(views) |> Enum.sort() == [:extra, :monitoring])
  end

  test "a revision read continuously survives far more newer builds than the cache holds", c do
    hot = bound_to!(c, 4)
    hot_key = {@org, c.mission, hot}

    for n <- 1..24 do
      other = compile(c.mission, n)
      RevisionPlans.monitoring(@org, c.mission, [other])
      :sys.get_state(RevisionPlans)
      # Every read of the hot revision refreshes its recency.
      assert %{^hot => _} = RevisionPlans.monitoring(@org, c.mission, [hot])
    end

    assert [{^hot_key, _at, _views}] = :ets.lookup(RevisionPlans, hot_key)
    # Only a few others fit beside it: the ones never read again were evicted, oldest first.
    assert length(keys(c)) <= 6
  end

  test "a revision nobody reads again is the one that leaves", c do
    cold = bound_to!(c, 3)

    for n <- 1..6 do
      RevisionPlans.monitoring(@org, c.mission, [compile(c.mission, n)])
      :sys.get_state(RevisionPlans)
    end

    assert :ets.lookup(RevisionPlans, {@org, c.mission, cold}) == []
  end

  test "a plan not yet visible is answered and not kept", c do
    revision = "revision-not-stored-#{System.unique_integer([:positive])}"

    assert RevisionPlans.monitoring(@org, c.mission, [revision]) == %{}

    assert :skipped ==
             RevisionPlans.view(@org, c.mission, revision, :v, fn -> {:skip, :skipped} end)

    :sys.get_state(RevisionPlans)

    assert :ets.lookup(RevisionPlans, {@org, c.mission, revision}) == []
  end

  test "an empty batch reads nothing", c do
    assert {0, %{}} = plan_reads(fn -> RevisionPlans.monitoring(@org, c.mission, []) end)
  end
end

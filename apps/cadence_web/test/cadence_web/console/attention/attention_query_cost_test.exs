defmodule CadenceWeb.Console.Attention.AttentionQueryCostTest do
  @moduledoc """
  What the attention read costs in database queries, on an empty mission with read models seeded:
  one fixed number per registered source, never per spacecraft (ADR-026 section 5). The ceilings are
  the measured values; a source that reads more per load fails here. BUG-S4-1 in
  `docs/architecture/area-split-decisions.md` records that the whole action-queue request is above the 50-query budget.
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.Attention.Issues
  alias CadenceWeb.MissionReadModelFixtures
  alias CadenceWeb.TestFixtures

  # Measured at S4b. Before S4a: load 52, counts 24, GET /counts 50, GET /action-queue 127. After S4a: load 38
  # (the sources alone), counts 24, GET /counts 50, GET /action-queue 112. S4b makes the queue's own kinds
  # sources too, so `Attention.load` is now the whole queue (103; +9 for the members the request names);
  # the request is unchanged at 112.
  @load_ceiling 103
  @counts_ceiling 24
  @ops_counts_ceiling 50
  @action_queue_ceiling 112

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org)
    mission = TestFixtures.persist_mission!(org)
    MissionReadModelFixtures.seed_mission_read_models(org.organization_id, mission.mission_id)

    conn = TestFixtures.member_conn(user)
    base = "/api/v1/missions/#{mission.mission_id}"
    scope = get(conn, base <> "/counts").assigns.current_scope

    %{conn: conn, base: base, scope: scope, org: org.organization_id, mission: mission.mission_id}
  end

  test "Attention.load stays at its ceiling", c do
    queries = count_queries(fn -> {:ok, _loaded} = Issues.load(c.scope, c.mission) end)
    assert queries <= @load_ceiling, "Attention.load ran #{queries} queries"
  end

  test "Attention.counts stays at its ceiling", c do
    queries = count_queries(fn -> Issues.counts(c.org, c.mission) end)
    assert queries <= @counts_ceiling, "Attention.counts ran #{queries} queries"
  end

  test "GET /counts stays at its ceiling", c do
    queries = count_queries(fn -> get(c.conn, c.base <> "/counts") end)
    assert queries <= @ops_counts_ceiling, "GET /counts ran #{queries} queries"
  end

  test "GET /action-queue stays at its ceiling", c do
    queries = count_queries(fn -> get(c.conn, c.base <> "/action-queue") end)
    assert queries <= @action_queue_ceiling, "GET /action-queue ran #{queries} queries"
  end

  defp count_queries(fun) do
    {:ok, counter} = Agent.start_link(fn -> 0 end)
    id = "attention-query-cost-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      id,
      [:cadence, :repo, :query],
      fn _event, _measurements, _meta, counter -> Agent.update(counter, &(&1 + 1)) end,
      counter
    )

    try do
      fun.()
      Agent.get(counter, & &1)
    after
      :telemetry.detach(id)
    end
  end
end

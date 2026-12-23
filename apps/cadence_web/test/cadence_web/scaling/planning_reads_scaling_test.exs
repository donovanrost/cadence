defmodule CadenceWeb.Scaling.PlanningReadsScalingTest do
  @moduledoc """
  R103 (QA-6301): the plan detail reads each thing once. The statements of one `GET
  /contact-plans/:id` are captured and counted by table: the ground stations once (the station
  index is passed down, not read by each part), and, for a plan that was approved and executed, the
  execution items once beside the repair chain's own read (the state, the confirmation summary and the provider freeze share one read).
  """
  use CadenceWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Cadence.Platform.Repo
  alias CadenceWeb.Console.ContactPlanning.SchedulingRunner
  alias CadenceWeb.{ContactPlanningFixtures, TestFixtures}

  setup do
    org = TestFixtures.persist_org!()
    admin = TestFixtures.persist_user!()
    membership = TestFixtures.grant_membership!(admin, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)
    ContactPlanningFixtures.approve_directly!(org, admin, membership, mission)

    %{
      org: org,
      mission: mission,
      admin: admin,
      membership: membership,
      base: "/api/v1/missions/#{mission.mission_id}/contact-plans"
    }
  end

  # The SQL of every statement `fun` runs in this process (and its Tasks), as strings.
  defp statements(fun) do
    me = self()
    ref = make_ref()
    id = {__MODULE__, ref}

    :telemetry.attach(
      id,
      [:cadence, :repo, :query],
      fn _event, _measure, meta, _config -> send(me, {ref, meta.query}) end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(id)
    end

    drain(ref, [])
  end

  defp drain(ref, acc) do
    receive do
      {^ref, query} -> drain(ref, [query | acc])
    after
      200 -> acc
    end
  end

  defp reads(statements, table),
    do: Enum.count(statements, &(&1 =~ ~r/\A\s*SELECT.*FROM "[a-z_]+"\."#{table}"/s))

  defp get_detail(c, plan_id) do
    conn = c.admin |> TestFixtures.member_conn() |> get("#{c.base}/#{plan_id}")
    assert json_response(conn, 200)
  end

  test "a draft's detail reads the ground stations once", c do
    fixture =
      ContactPlanningFixtures.plan_fixture(c.org, c.admin, c.membership, c.mission,
        opportunities: 2
      )

    plan_id = fixture.plan.contact_plan_id
    sql = statements(fn -> get_detail(c, plan_id) end)

    assert reads(sql, "ground_stations") == 1, table_counts(sql)
    # R111 (QA-10301): the repair links, the repair of the plan and its head run are one read.
    assert reads(sql, "fleet_planning_runs") == 1, table_counts(sql)
  end

  test "a plan whose booking windows have closed reads its passes and their searches once", c do
    fixture =
      ContactPlanningFixtures.plan_fixture(c.org, c.admin, c.membership, c.mission,
        opportunities: 3
      )

    ids = Enum.map(fixture.planning.snapshots, & &1.contact_opportunity_snapshot_id)

    Repo.update_all(
      from(s in "contact_opportunity_snapshots",
        prefix: "contact_planning",
        where: s.contact_opportunity_snapshot_id in ^ids,
        update: [set: [expires_at: fragment("now() - interval '2 days'")]]
      ),
      []
    )

    plan_id = fixture.plan.contact_plan_id
    sql = statements(fn -> get_detail(c, plan_id) end)

    # R122 (QA-MS305): the expired set and the `expired` items are made from the passes the read
    # has loaded; they are not read again with their searches (one read for the passes, one for
    # the searches the passes carry).
    detail = get_detail(c, plan_id)["data"]
    assert detail["expired"]["count"] == 3
    assert reads(sql, "contact_plan_opportunity_refs") == 1, table_counts(sql)
    assert reads(sql, "contact_planning_searches") == 1, table_counts(sql)
  end

  test "the demand reads the requirement-version columns it words and counts with, not the documents",
       c do
    fixture =
      ContactPlanningFixtures.plan_fixture(c.org, c.admin, c.membership, c.mission,
        opportunities: 2
      )

    plan_id = fixture.plan.contact_plan_id
    sql = statements(fn -> get_detail(c, plan_id) end)

    # R150 (QA-MS3c02): the demand reads its pinned requirement versions (one row per spacecraft at
    # 500 craft) by `VALUES` pins; the constraint documents and the domain validation of each row
    # are not needed to word a plan's rules.
    pinned =
      Enum.filter(
        sql,
        &(&1 =~
            ~r/FROM "contact_planning"\."contact_requirement_versions" AS c0 INNER JOIN \(VALUES/)
      )

    assert [statement] = pinned, table_counts(sql)
    assert statement =~ "max_gap_seconds"
    refute statement =~ "provider_constraints_document", statement
    refute statement =~ "approval_policy_document", statement
  end

  # A plan approved by the admin (mission set to 'direct') and executed: the fixture route is not
  # bookable, so its execution ends failed, and the plan reads as executing or interrupted.
  defp executed_plan!(c) do
    fixture =
      ContactPlanningFixtures.plan_fixture(c.org, c.admin, c.membership, c.mission,
        opportunities: 2
      )

    plan_id = fixture.plan.contact_plan_id
    :ok = SchedulingRunner.subscribe(c.mission.mission_id)
    conn = TestFixtures.member_conn(c.admin)

    submit =
      post(conn, "#{c.base}/#{plan_id}/submit", %{
        "expected_version" => 1,
        "operation_id" => "s-#{plan_id}"
      })

    assert json_response(submit, 200)

    approve =
      post(conn, "#{c.base}/#{plan_id}/approve", %{
        "expected_version" => 1,
        "operation_id" => "a-#{plan_id}"
      })

    assert json_response(approve, 202)

    assert_receive {:scheduling_progress, %{kind: :execute, id: ^plan_id, state: final}}
                   when final in [:finished, :failed],
                   30_000

    # Executing with no session running it: the state is read from the items (`interrupted`).
    Repo.update_all(
      from(p in "contact_plans",
        prefix: "contact_planning",
        where: p.contact_plan_id == ^plan_id,
        update: [set: [lifecycle_state: "executing"]]
      ),
      []
    )

    plan_id
  end

  test "an executed plan's detail reads the stations and the execution items once", c do
    plan_id = executed_plan!(c)
    sql = statements(fn -> get_detail(c, plan_id) end)

    assert reads(sql, "ground_stations") == 1, table_counts(sql)

    # R122 (QA-MS305): the repair chain takes the items the read already has for the approved
    # version; the state, the confirmation summary and the provider freeze share that one read.
    assert reads(sql, "contact_plan_execution_items") == 1, table_counts(sql)
    assert reads(sql, "fleet_planning_runs") == 1, table_counts(sql)
  end

  test "the days strip reads the same statements for 3 days as for 14", c do
    days = for offset <- 0..13, do: dated_plan!(c, offset)
    first = hd(days)

    window = fn count ->
      to = Date.add(first, count - 1)
      statements(fn -> read(c, "/days?from=#{first}&to=#{to}") end)
    end

    small = window.(3)
    large = window.(14)

    assert length(large) == length(small),
           "3 days: #{table_counts(small)}, 14 days: #{table_counts(large)}"

    # One read of the plans' execution counts for the strip, whatever the days.
    assert reads(large, "contact_plan_execution_items") <= 1, table_counts(large)
  end

  # A draft plan whose passes are moved `offset` days from the first plan's day; returns its day.
  defp dated_plan!(c, offset) do
    fixture =
      ContactPlanningFixtures.plan_fixture(c.org, c.admin, c.membership, c.mission,
        opportunities: 1
      )

    ids = Enum.map(fixture.planning.snapshots, & &1.contact_opportunity_snapshot_id)

    Repo.update_all(
      from(s in "contact_opportunity_snapshots",
        prefix: "contact_planning",
        where: s.contact_opportunity_snapshot_id in ^ids,
        update: [
          set: [
            starts_at: fragment("? + make_interval(days => ?)", s.starts_at, ^offset),
            ends_at: fragment("? + make_interval(days => ?)", s.ends_at, ^offset)
          ]
        ]
      ),
      []
    )

    # The plan's window is the version's stored span.
    Repo.update_all(
      from(v in "contact_plan_versions",
        prefix: "contact_planning",
        where: v.contact_plan_id == ^fixture.plan.contact_plan_id,
        update: [
          set: [
            passes_start_at: fragment("? + make_interval(days => ?)", v.passes_start_at, ^offset),
            passes_end_at: fragment("? + make_interval(days => ?)", v.passes_end_at, ^offset)
          ]
        ]
      ),
      []
    )

    Process.put({__MODULE__, :base}, Process.get({__MODULE__, :base}) || fixture_day(c, fixture))
    Date.add(Process.get({__MODULE__, :base}), offset)
  end

  defp fixture_day(c, fixture),
    do: c.admin |> get_detail_day(c, fixture.plan.contact_plan_id) |> Date.from_iso8601!()

  test "the day's plans and its current plan read the executing plans' items in one statement",
       c do
    ids = for _plan <- 1..3, do: executed_plan!(c)
    day = c.admin |> get_detail_day(c, hd(ids))

    list = statements(fn -> read(c, "?day=#{day}") end)
    current = statements(fn -> read(c, "/current?day=#{day}") end)

    # `/current` reads the list, then the chosen plan's detail (its one item read, as above).
    assert reads(list, "contact_plan_execution_items") == 1, table_counts(list)

    assert read(c, "?day=#{day}")["data"]["plans"] |> Enum.map(& &1["state"]) |> Enum.uniq() ==
             ["interrupted"]

    assert reads(current, "contact_plan_execution_items") == 2, table_counts(current)
  end

  defp get_detail_day(_admin, c, plan_id) do
    %{"data" => plan} = get_detail(c, plan_id)
    plan["passes"] |> hd() |> Map.fetch!("starts_at") |> String.slice(0, 10)
  end

  defp read(c, path) do
    conn = c.admin |> TestFixtures.member_conn() |> get(c.base <> path)
    assert json_response(conn, 200)
  end

  defp table_counts(sql) do
    sql
    |> Enum.map(&(Regex.run(~r/FROM "([a-z_]+)"\."([a-z_]+)"/, &1) |> List.wrap() |> List.last()))
    |> Enum.frequencies()
    |> inspect()
  end
end

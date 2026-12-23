defmodule CadenceWeb.Scaling.ContactPlanningScalingTest do
  @moduledoc """
  R41 (QA-2013, QA-2218 to QA-2220, QA-2222): the contact planning reads do not grow with the fleet
  or with the plans. A world is a mission with `fleet` spacecraft, three requirement templates and
  `plans` draft plans of three passes each (fleet 4 vs 40 with two plans, or plans 4 vs 40 with a
  fleet of four).

  The plans list and the plan detail are constant in both. The reads that name the fleet by design
  (the planning summary and the template list say who each template applies to, the day strip's
  demand needs the templates' targets) read it once, whatever the number of templates: their
  statements are equal and the rows follow the fleet (`:output`), where a read per template
  would show as more statements.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.ContactPlanning.ContactRequirements
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Repo
  alias CadenceWeb.{ContactPlanningFixtures, ScalingWorlds, TestFixtures}

  @day "2027-01-01"
  @interval_schedule %{
    "type" => "fixed_interval",
    "anchor_at" => "2026-01-01T00:00:00Z",
    "interval_seconds" => 21_600,
    "window_offset_seconds" => 0,
    "window_duration_seconds" => 21_600
  }
  @daily_schedule %{
    "type" => "daily",
    "anchor_at" => "2026-01-01T00:00:00Z",
    "time_utc" => "06:00:00",
    "window_offset_seconds" => 0,
    "window_duration_seconds" => 21_600
  }

  setup_all do
    %{
      spacecraft: Scaling.worlds(&world(&1, 2)),
      history: Scaling.worlds(&world(4, &1)),
      passes: Scaling.worlds(&world(4, 2, &1)),
      runs: Scaling.worlds(&world(4, 2, 1, &1))
    }
  end

  defp world(fleet, plans, opportunities \\ 3, runs \\ 1) do
    world = ScalingWorlds.mission(spacecraft: fleet)
    author = TestFixtures.persist_user!()
    membership = TestFixtures.grant_membership!(author, world.org, role: :member)
    [craft | _rest] = world.spacecraft

    for target <- [
          %{"kind" => "spacecraft_ids", "spacecraft_ids" => [craft.spacecraft_id]},
          %{"kind" => "plane", "plane" => 1},
          %{"kind" => "plane", "plane" => 2}
        ] do
      conn = post(world.conn, world.base <> "/contact-planning/templates", template(target))
      assert conn.status == 201
    end

    plan_ids =
      for _plan <- 1..plans//1 do
        fixture =
          ContactPlanningFixtures.plan_fixture(world.org, author, membership, world.mission,
            craft: craft,
            opportunities: opportunities,
            runs: runs
          )

        fixture.plan.contact_plan_id
      end

    Map.put(world, :plan_ids, plan_ids)
  end

  defp template(target, schedule \\ @interval_schedule) do
    %{
      "name" => "Downlinks #{System.unique_integer([:positive])}",
      "target" => target,
      "document" => %{
        "schedule" => schedule,
        "requirement" => %{
          "service_direction" => "downlink",
          "contact_intent" => "recurring_payload_downlink",
          "success_measure" => "minimum_duration",
          "minimum_duration_seconds" => 300,
          "preferred_duration_seconds" => 300,
          "minimum_data_volume_bytes" => nil,
          "contact_count" => 1,
          "minimum_separation_seconds" => 0,
          "priority" => "routine",
          "provider_constraints_document" => %{"allowed" => [], "excluded" => []},
          "station_constraints_document" => %{"allowed" => [], "excluded" => []},
          "policy_constraints_document" => %{},
          "approval_policy_document" => %{"mode" => "manual"},
          "rationale" => "Scaling",
          "metadata" => %{}
        },
        "catch_up_policy" => %{
          "maximum_occurrences_per_run" => 8,
          "maximum_lookback_seconds" => 86_400
        }
      }
    }
  end

  defp read(world, path) do
    conn = get(world.conn, world.base <> path)
    assert conn.status == 200, "#{path} answered #{conn.status}"
    conn
  end

  for quantity <- [:spacecraft, :history] do
    test "GET /contact-plans is the same read whatever the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "GET /contact-plans [R41]", quantity: unquote(quantity), class: :output],
        fn world ->
          conn = read(world, "/contact-plans?day=#{@day}")
          assert length(json_response(conn, 200)["data"]["plans"]) == length(world.plan_ids)
          conn
        end
      )
    end

    test "GET /contact-plans/:id is the same read whatever the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "GET /contact-plans/:id [R41]", quantity: unquote(quantity)],
        fn world ->
          conn = read(world, "/contact-plans/#{hd(world.plan_ids)}")

          assert %{"passes" => [_, _, _], "passes_page" => %{"total" => 3}} =
                   json_response(conn, 200)["data"]

          conn
        end
      )
    end

    test "GET /contact-plans/:id/passes is a page's cost whatever the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "GET /contact-plans/:id/passes [R41]", quantity: unquote(quantity)],
        fn world ->
          conn = read(world, "/contact-plans/#{hd(world.plan_ids)}/passes?offset=1&limit=2")
          assert length(json_response(conn, 200)["data"]["passes"]) == 2
          conn
        end
      )
    end

    test "GET /contact-plans/setup counts in SQL whatever the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [
          endpoint: "GET /contact-plans/setup [R41]",
          quantity: unquote(quantity),
          class: :constant
        ],
        fn world -> read(world, "/contact-plans/setup?day=#{@day}") end
      )
    end
  end

  for path <- ["/contact-planning", "/contact-planning/templates"] do
    test "GET #{path} does not read the fleet whatever its size", ctx do
      Scaling.assert_scales(
        ctx.history,
        [endpoint: "GET #{unquote(path)} [R41]", quantity: :history],
        fn world -> read(world, unquote(path)) end
      )

      Scaling.assert_scales(
        ctx.spacecraft,
        [endpoint: "GET #{unquote(path)} [R76]", quantity: :spacecraft],
        fn world -> read(world, unquote(path)) end
      )
    end
  end

  for path <- [
        "/contact-plans/days?from=#{@day}&to=2027-01-03",
        "/contact-plans/demand?day=#{@day}"
      ] do
    test "GET #{path} does not read the fleet whatever its size", ctx do
      Scaling.assert_scales(
        ctx.spacecraft,
        [endpoint: "GET #{unquote(path)} [R76]", quantity: :spacecraft],
        fn world -> read(world, unquote(path)) end
      )
    end
  end

  # R76 (QA-4101): a fleet-wide daily template, materialized, so every craft has a requirement
  # overlapping each day. The day strip reads one row per day, not the requirements.
  defp demand_world(fleet) do
    world = ScalingWorlds.mission(spacecraft: fleet)
    author = TestFixtures.persist_user!()
    membership = TestFixtures.grant_membership!(author, world.org, role: :organization_admin)
    ids = Enum.map(world.spacecraft, & &1.spacecraft_id)

    target = %{"kind" => "spacecraft_ids", "spacecraft_ids" => ids}

    conn =
      post(
        world.conn,
        world.base <> "/contact-planning/templates",
        template(target, @daily_schedule)
      )

    assert conn.status == 201

    scope =
      Scope.new(%{
        user: author,
        organization_id: world.org.organization_id,
        organization_membership: membership
      })

    assert {:ok, _summary} =
             ContactRequirements.materialize_active_templates(
               scope,
               world.mission.mission_id,
               ~U[2027-01-01 00:00:00Z],
               ~U[2027-01-04 00:00:00Z],
               now: ~U[2026-12-31 12:00:00Z]
             )

    world
  end

  test "GET /contact-plans/days counts the requirements in SQL whatever the fleet" do
    worlds = Scaling.worlds(&demand_world/1)

    Scaling.assert_scales(
      worlds,
      [endpoint: "GET /contact-plans/days [R76]", quantity: :spacecraft],
      fn world ->
        conn = read(world, "/contact-plans/days?from=#{@day}&to=2027-01-03")
        assert conn.status == 200
        conn
      end
    )
  end

  # R59 (DEC-R59-2): the passes of a plan are read in a fixed number of statements, whatever their
  # number (passes per plan 4 vs 40, two plans, a fleet of four).
  test "GET /contact-plans/:id reads a fixed number of statements whatever the passes per plan",
       ctx do
    Scaling.assert_scales(
      ctx.passes,
      [endpoint: "GET /contact-plans/:id [R59]", quantity: :passes, class: :output],
      fn world ->
        conn = read(world, "/contact-plans/#{hd(world.plan_ids)}")
        assert %{"passes_page" => %{"total" => total}} = json_response(conn, 200)["data"]
        assert total in [4, 40]
        conn
      end
    )
  end

  test "GET /contact-plans is the same read whatever the passes per plan", ctx do
    Scaling.assert_scales(
      ctx.passes,
      [endpoint: "GET /contact-plans [R59]", quantity: :passes],
      fn world ->
        conn = read(world, "/contact-plans?day=#{@day}")
        assert length(json_response(conn, 200)["data"]["plans"]) == length(world.plan_ids)
        conn
      end
    )
  end

  # R59 (DEC-R59-2): the plan detail reads the plan's passes (with their searches) once, whatever
  # their number or the number of requirements they come from. It had read them once for the
  # screen and again for each of the expiry rule, the approved handoff and the skipped passes.
  test "GET /contact-plans/:id reads the plan's passes once", ctx do
    for world <- [ctx.passes.large, ctx.runs.large] do
      conn = read(world, "/contact-plans/#{hd(world.plan_ids)}")
      statements = conn.private.cadence_request_cost.statements

      reads = fn column ->
        statements
        |> Enum.filter(fn {sql, _count} -> String.contains?(sql, column) end)
        |> Enum.map(&elem(&1, 1))
        |> Enum.sum()
      end

      assert reads.(~s("contact_planning"."contact_planning_searches")) == 1
      assert reads.("evaluation_document") == 1
    end
  end

  # R63 (QA-5901): the plan detail reads the plan and its version once each, whatever the passes,
  # the requirements or the other plans (the repair chain, the approved handoff, the skipped passes
  # and the expiry rule took them from the one read), and the repair links once for the chain and
  # the repair header together.
  test "GET /contact-plans/:id reads the plan and its version once", ctx do
    for world <- [ctx.passes.small, ctx.passes.large, ctx.runs.large, ctx.history.large] do
      # The first read of a mission looks its organization up (one statement, once).
      read(world, "/contact-plans/#{hd(world.plan_ids)}")
      conn = read(world, "/contact-plans/#{hd(world.plan_ids)}")
      statements = conn.private.cadence_request_cost.statements

      reads = fn sql_part ->
        statements
        |> Enum.filter(fn {sql, _count} -> String.contains?(sql, sql_part) end)
        |> Enum.map(&elem(&1, 1))
        |> Enum.sum()
      end

      # The whole request for a draft plan is 39 statements (49 before R63, with the plan read 5
      # times, its version 5 times and the repair links twice).
      assert conn.private.cadence_request_cost.queries <= 39
      assert reads.(~s(FROM "contact_planning"."contact_plans" AS)) == 1
      assert reads.(~s(FROM "contact_planning"."contact_plan_versions" AS)) == 1

      # R111: the mission's planning runs, read once for the chain, the header and `repair_of`.
      assert reads.(~s(FROM "contact_planning"."fleet_planning_runs")) == 1
    end
  end

  # R63: the plan list selects the columns a row shows. The version's documents (coverage, policy
  # snapshot, run refs) and its pass-id arrays stay with the detail read.
  test "GET /contact-plans does not select the version's documents", ctx do
    conn = read(ctx.passes.large, "/contact-plans?day=#{@day}")

    [{list, 1}] =
      for {sql, count} <- conn.private.cadence_request_cost.statements,
          String.contains?(sql, "pass_count"),
          do: {sql, count}

    for column <-
          ~w(coverage_document policy_snapshot_document planning_run_refs_document
             selected_snapshot_ids rejected_snapshot_ids content_sha256 rationale) do
      refute String.contains?(list, column), "the plan list selects #{column}"
    end
  end

  test "the worlds' plans have their passes", ctx do
    assert Repo.aggregate(Cadence.ContactPlanning.Plans.Store.ContactPlanRow, :count) >=
             length(ctx.history.large.plan_ids)
  end
end

defmodule CadenceWeb.Console.ContactPlanning.ContactPlanCurrentAPITest do
  @moduledoc "R96 (QA-5403): the day's plan is one read beside the day's plans, not after them."
  use CadenceWeb.ConnCase, async: false

  alias CadenceWeb.{ContactPlanningFixtures, TestFixtures}

  setup do
    org = TestFixtures.persist_org!()
    admin = TestFixtures.persist_user!()
    member = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(admin, org, role: :organization_admin)
    membership = TestFixtures.grant_membership!(member, org, role: :member)
    mission = TestFixtures.persist_mission!(org)

    fixture =
      ContactPlanningFixtures.plan_fixture(org, member, membership, mission, opportunities: 2)

    base = "/api/v1/missions/#{mission.mission_id}/contact-plans"
    plan_id = fixture.plan.contact_plan_id

    %{"data" => plan} =
      admin |> TestFixtures.member_conn() |> get("#{base}/#{plan_id}") |> json_response(200)

    day = plan["passes"] |> hd() |> Map.fetch!("starts_at") |> String.slice(0, 10)
    %{admin: admin, base: base, plan_id: plan_id, day: day, detail: plan}
  end

  defp read(c, query, status \\ 200),
    do:
      c.admin
      |> TestFixtures.member_conn()
      |> get(c.base <> "/current" <> query)
      |> json_response(status)

  test "answers the day's plan in the shape of the plan detail", c do
    %{"data" => %{"plan" => plan}} = read(c, "?day=#{c.day}")

    assert plan["id"] == c.plan_id
    assert plan == c.detail
  end

  test "a day without a plan answers null, not an error", c do
    assert %{"data" => %{"plan" => nil}} = read(c, "?day=2001-01-01")
  end

  test "a version reads that version of the day's plan", c do
    %{"data" => %{"plan" => plan}} = read(c, "?day=#{c.day}&version=1")
    assert plan["id"] == c.plan_id
    assert plan["version"] == 1
  end

  test "a missing or malformed day or version is refused", c do
    assert %{"error" => _} = read(c, "", 422)
    assert %{"error" => _} = read(c, "?day=tomorrow", 422)
    assert %{"error" => _} = read(c, "?day=#{c.day}&version=x", 422)
  end
end

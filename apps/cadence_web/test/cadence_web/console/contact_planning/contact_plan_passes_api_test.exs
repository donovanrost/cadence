defmodule CadenceWeb.Console.ContactPlanning.ContactPlanPassesAPITest do
  @moduledoc "R41 (QA-2222): plan detail carries a page of the plan's passes; the rest are paged."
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
      ContactPlanningFixtures.plan_fixture(org, member, membership, mission, opportunities: 3)

    %{
      admin: admin,
      base: "/api/v1/missions/#{mission.mission_id}/contact-plans/#{fixture.plan.contact_plan_id}"
    }
  end

  defp data(c, path, status \\ 200),
    do: c.admin |> TestFixtures.member_conn() |> get(c.base <> path) |> json_response(status)

  test "the detail's first page is the whole plan when it fits, with the total", c do
    %{"data" => plan} = data(c, "")

    assert length(plan["passes"]) == 3
    assert plan["passes_page"] == %{"total" => 3, "offset" => 0, "limit" => 500}
    assert plan["counts"]["passes"] == 3
  end

  test "the passes endpoint pages the same passes in the same order", c do
    %{"data" => plan} = data(c, "")
    ids = Enum.map(plan["passes"], & &1["snapshot_id"])

    pages =
      for offset <- [0, 1, 2] do
        %{"data" => page} = data(c, "/passes?offset=#{offset}&limit=1")
        assert page["passes_page"] == %{"total" => 3, "offset" => offset, "limit" => 1}
        Enum.map(page["passes"], & &1["snapshot_id"])
      end

    assert pages == [Enum.slice(ids, 0, 1), Enum.slice(ids, 1, 1), Enum.slice(ids, 2, 1)]
    assert %{"data" => %{"passes" => []}} = data(c, "/passes?offset=3")

    %{"data" => [first | _]} = %{"data" => plan["passes"]}
    assert %{"data" => %{"passes" => [one]}} = data(c, "/passes?offset=0&limit=1")
    assert Map.keys(one) |> Enum.sort() == Map.keys(first) |> Enum.sort()
  end

  test "a bad offset or limit, or an unknown plan, is refused", c do
    assert %{"error" => _} = data(c, "/passes?offset=-1", 422)
    assert %{"error" => _} = data(c, "/passes?limit=many", 422)

    assert c.admin
           |> TestFixtures.member_conn()
           |> get(String.replace(c.base, ~r{/contact-plans/.*}, "/contact-plans/nope/passes"))
           |> json_response(404)
  end
end

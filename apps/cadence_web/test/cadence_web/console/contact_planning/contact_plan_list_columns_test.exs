defmodule CadenceWeb.Console.ContactPlanning.ContactPlanListColumnsTest do
  @moduledoc """
  R63: the plans list reads columns of the plan and its version, not the version's documents. A
  mixed set (a clean draft, a draft with conflicts and unsatisfied requirements, a draft a newer
  requirement version has overtaken, a canceled plan) answers each list row as the plan's own
  detail does: the same state, window, author, counts, times and readiness, and the counts the
  stored documents hold.
  """
  use CadenceWeb.ConnCase, async: false

  import Ecto.Query

  alias Cadence.ContactPlanning.ContactRequirements.ContactRequirements
  alias Cadence.ContactPlanning.Plans.Store.{ContactPlanRow, ContactPlanVersionRow}
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Repo
  alias CadenceWeb.{ContactPlanningFixtures, TestFixtures}

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    membership = TestFixtures.grant_membership!(user, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)

    %{
      org: org,
      user: user,
      membership: membership,
      mission: mission,
      base: "/api/v1/missions/#{mission.mission_id}"
    }
  end

  defp get_json(c, path), do: c.user |> TestFixtures.member_conn() |> get(c.base <> path)

  defp plan(c),
    do: ContactPlanningFixtures.plan_fixture(c.org, c.user, c.membership, c.mission)

  test "each list row says what the plan's detail says, on a mixed set", c do
    clean = plan(c)
    crowded = plan(c)
    overtaken = plan(c)
    canceled = plan(c)

    Repo.update_all(
      from(v in ContactPlanVersionRow,
        where: v.contact_plan_id == ^crowded.plan.contact_plan_id
      ),
      set: [
        conflict_document: %{"value" => %{"clear" => false, "items" => [%{"code" => "overlap"}]}},
        unsatisfied_document: %{
          "value" => %{"clear" => false, "requirements" => [%{"id" => "a"}, %{"id" => "b"}]}
        }
      ]
    )

    Repo.update_all(
      from(p in ContactPlanRow, where: p.contact_plan_id == ^canceled.plan.contact_plan_id),
      set: [lifecycle_state: "canceled"]
    )

    scope =
      Scope.new(%{
        user: c.user,
        organization_id: c.org.organization_id,
        organization_membership: c.membership
      })

    {:ok, _, _} =
      ContactRequirements.version(
        scope,
        c.mission.mission_id,
        overtaken.requirement.contact_requirement_id,
        1,
        %{priority: :critical}
      )

    rows =
      c
      |> get_json("/contact-plans")
      |> json_response(200)
      |> get_in(["data", "plans"])
      |> Map.new(&{&1["id"], &1})

    assert map_size(rows) == 4

    for fixture <- [clean, crowded, overtaken, canceled] do
      id = fixture.plan.contact_plan_id
      row = rows[id]
      detail = c |> get_json("/contact-plans/#{id}") |> json_response(200) |> Map.fetch!("data")

      # What both say, the same way. The detail adds the station conflicts to the conflicts and
      # to readiness; nothing here has any.
      for key <- ~w(id version state superseded window author created_at version_created_at
                    updated_at repair_of approval_setting ready_to_approve counts) do
        assert row[key] == detail[key], "#{key} of #{id}: list #{inspect(row[key])}"
      end
    end

    assert rows[clean.plan.contact_plan_id]["counts"] ==
             %{
               "passes" => 1,
               "locked" => 0,
               "minutes" => 15,
               "conflicts" => 0,
               "unsatisfied" => 0
             }

    assert rows[clean.plan.contact_plan_id]["ready_to_approve"] == true

    assert %{"conflicts" => 1, "unsatisfied" => 2} =
             rows[crowded.plan.contact_plan_id]["counts"]

    assert rows[crowded.plan.contact_plan_id]["ready_to_approve"] == false

    assert %{"state" => "superseded", "superseded" => %{"reason" => "requirement_changed"}} =
             rows[overtaken.plan.contact_plan_id]

    assert %{"state" => "canceled", "superseded" => nil} =
             rows[canceled.plan.contact_plan_id]
  end
end

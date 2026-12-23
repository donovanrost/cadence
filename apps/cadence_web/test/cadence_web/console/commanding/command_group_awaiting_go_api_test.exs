defmodule CadenceWeb.Console.Commanding.CommandGroupAwaitingGoAPITest do
  @moduledoc """
  QA-11701 (R124): `GET /command-groups/awaiting-go?target=scid:N`, what the phone's "Your GO" shows
  in one read: the oldest request awaiting the viewer's GO on that spacecraft, with its re-check and
  its HOLD acknowledgements, or null. Each section is the body of the read it replaces.
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.{CommandAuthoringFixtures, ExactCommandAuthoringFixtures}
  alias CadenceWeb.TestFixtures

  setup do
    org = TestFixtures.persist_org!()
    requester = TestFixtures.persist_user!(display_name: "Requester")
    approver = TestFixtures.persist_user!(display_name: "Approver")
    TestFixtures.grant_membership!(requester, org, role: :organization_admin)
    TestFixtures.grant_membership!(approver, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)
    model = ExactCommandAuthoringFixtures.activate!(org.organization_id, mission.mission_id)

    crafts =
      for i <- 1..3 do
        craft = TestFixtures.persist_spacecraft!(mission, display_name: "SC-#{i}", scid: i)

        endpoint =
          CommandAuthoringFixtures.target!(org.organization_id, mission.mission_id, %{
            spacecraft_id: craft.spacecraft_id
          })

        Cadence.CommandGroupFixtures.commandable_pass!(
          org.organization_id,
          mission.mission_id,
          craft.spacecraft_id
        )

        {craft.spacecraft_id, endpoint.source_endpoint_id}
      end

    %{
      requester: requester,
      approver: approver,
      mission: mission,
      ids: model.commands_by_name,
      crafts: crafts
    }
  end

  defp base(c), do: "/api/v1/missions/#{c.mission.mission_id}"
  defp as(user), do: TestFixtures.member_conn(user)

  defp awaiting(c, user, target),
    do: user |> as() |> get(base(c) <> "/command-groups/awaiting-go?target=#{target}")

  # A request to SC-1 and SC-2 (a hazardous command, so it needs a second GO).
  defp submit(c, title, craft_indexes) do
    targets =
      for i <- craft_indexes do
        {id, endpoint} = Enum.at(c.crafts, i)
        %{"spacecraft_id" => id, "source_endpoint_id" => endpoint}
      end

    body = %{
      "title" => title,
      "log_entry" => "Reset",
      "targets" => targets,
      "commands" => [
        %{"command_id" => c.ids["SET_COUNTER"], "argument_values_json" => ~s({"amount":2})}
      ]
    }

    pre =
      c.requester
      |> as()
      |> post(base(c) <> "/command-groups/preflight", body)
      |> json_response(200)
      |> Map.fetch!("data")

    acks =
      for %{"result" => "hold", "ackable" => true} = check <- pre["checks"],
          do: %{"key" => check["key"], "hold_basis" => check["hold_basis"], "note" => "Seen."}

    c.requester
    |> as()
    |> post(
      base(c) <> "/command-groups",
      Map.merge(body, %{"preflight_digest" => pre["digest"], "acknowledged_holds" => acks})
    )
    |> json_response(201)
    |> get_in(["data", "id"])
  end

  defp steady(review),
    do: update_in(review["checks"], &Enum.map(&1, fn c -> Map.delete(c, "evidence") end))

  defp data(c, user, path),
    do: user |> as() |> get(base(c) <> path) |> json_response(200) |> Map.fetch!("data")

  test "the oldest request awaiting me on the craft, each section the body of its own read", c do
    old = submit(c, "Oldest", [0, 1])
    _newer = submit(c, "Newer", [0])
    _elsewhere = submit(c, "Other craft", [2])

    body = c |> awaiting(c.approver, "scid:1") |> json_response(200)

    assert %{"group" => group, "review" => review, "holds" => holds} = body["data"]
    assert group["id"] == old
    assert group["awaiting_me"] == true
    assert group == data(c, c.approver, "/command-groups/#{old}")
    # The re-check's contact window is "now"-relative, so it differs between two reads.
    assert steady(review) == steady(data(c, c.approver, "/command-groups/#{old}/preflight"))

    assert holds ==
             c.approver
             |> as()
             |> get(base(c) <> "/command-groups/#{old}/events?kind=hold_acknowledged")
             |> json_response(200)
             |> get_in(["data", "events"])
  end

  test "SC-2 names only the request that targets it", c do
    old = submit(c, "Oldest", [0, 1])
    _newer = submit(c, "Newer", [0])

    assert %{"data" => %{"group" => %{"id" => ^old}}} =
             c |> awaiting(c.approver, "scid:2") |> json_response(200)
  end

  test "a spacecraft id is taken as well as scid:<n>", c do
    old = submit(c, "Oldest", [0])
    {id, _endpoint} = hd(c.crafts)

    assert %{"data" => %{"group" => %{"id" => ^old}}} =
             c |> awaiting(c.approver, id) |> json_response(200)
  end

  test "null when nothing awaits the viewer on that craft", c do
    submit(c, "Oldest", [0, 1])

    # The requester can't give the GO on their own request; SC-3 has no request.
    assert %{"data" => nil} = c |> awaiting(c.requester, "scid:1") |> json_response(200)
    assert %{"data" => nil} = c |> awaiting(c.approver, "scid:3") |> json_response(200)
  end

  test "an unknown or malformed SCID is spacecraft_not_found", c do
    for target <- ["scid:99", "scid:abc", "scid:"] do
      body = c |> awaiting(c.approver, target) |> json_response(404)
      assert body["error"]["code"] == "spacecraft_not_found", target
    end
  end

  test "a read with no target is a 422 naming it", c do
    body =
      c.approver |> as() |> get(base(c) <> "/command-groups/awaiting-go") |> json_response(422)

    assert Map.has_key?(body["error"]["details"], "target")
  end
end

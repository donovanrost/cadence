defmodule CadenceWeb.Console.Commanding.CommandEncodingAPITest do
  @moduledoc """
  A group's Approve context in one request each (docs/apogee/api/commanding.md): the M24 encode
  preview per stacked command (`/encodings`) and the A1 brief per target and position (`/briefs`),
  under the same scope and authorization as the rest of the group's reads.
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.{CommandAuthoringFixtures, CommandGroupFixtures, ExactCommandAuthoringFixtures}
  alias CadenceWeb.TestFixtures

  @targets 6

  setup do
    org = TestFixtures.persist_org!()
    requester = TestFixtures.persist_user!(display_name: "Requester")
    TestFixtures.grant_membership!(requester, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)
    model = ExactCommandAuthoringFixtures.activate!(org.organization_id, mission.mission_id)

    targets =
      for i <- 1..@targets do
        craft = TestFixtures.persist_spacecraft!(mission, display_name: "SC-#{i}")

        endpoint =
          CommandAuthoringFixtures.target!(org.organization_id, mission.mission_id, %{
            spacecraft_id: craft.spacecraft_id
          })

        CommandGroupFixtures.commandable_pass!(
          org.organization_id,
          mission.mission_id,
          craft.spacecraft_id
        )

        %{
          "spacecraft_id" => craft.spacecraft_id,
          "source_endpoint_id" => endpoint.source_endpoint_id
        }
      end

    %{
      org: org,
      mission: mission,
      requester: requester,
      base: "/api/v1/missions/#{mission.mission_id}",
      ids: model.commands_by_name,
      targets: targets
    }
  end

  defp conn(c), do: TestFixtures.member_conn(c.requester)

  # A group of the first `n` targets: SET_SIGNED(counter: 7) at position 0, SET_COUNTER at 1.
  defp group(c, n \\ @targets) do
    body = %{
      "title" => "Encode me",
      "log_entry" => "Reset",
      "targets" => Enum.take(c.targets, n),
      "commands" => [
        %{
          "command_id" => c.ids["SET_SIGNED"],
          "argument_values_json" => Jason.encode!(%{"counter" => 7})
        },
        %{
          "command_id" => c.ids["SET_COUNTER"],
          "argument_values_json" => Jason.encode!(%{"amount" => 2})
        }
      ]
    }

    pre = c |> conn() |> post(c.base <> "/command-groups/preflight", body) |> json_response(200)

    acks =
      for %{"result" => "hold", "ackable" => true} = check <- pre["data"]["checks"],
          do: %{"key" => check["key"], "hold_basis" => check["hold_basis"], "note" => "Seen."}

    c
    |> conn()
    |> post(
      c.base <> "/command-groups",
      Map.merge(body, %{
        "preflight_digest" => pre["data"]["digest"],
        "acknowledged_holds" => acks
      })
    )
    |> json_response(201)
    |> get_in(["data", "id"])
  end

  defp get_data(c, path),
    do: c |> conn() |> get(c.base <> path) |> json_response(200)

  test "one request shows each stacked command's payload bytes; unknown groups 404", c do
    id = group(c)

    assert [
             %{
               "position" => 0,
               "outcome" => "encoded",
               "scope" => "command_payload",
               "size_bytes" => size,
               "hex" => hex,
               "base64" => base64
             },
             %{"position" => 1, "outcome" => "encoded"}
           ] = get_data(c, "/command-groups/#{id}/encodings")["data"]["encodings"]

    assert size > 0
    assert Base.decode16!(hex) == Base.decode64!(base64)
    assert byte_size(Base.decode16!(hex)) == size

    assert %{"error" => %{"code" => "command_group_not_found"}} =
             c |> conn() |> get(c.base <> "/command-groups/nope/encodings") |> json_response(404)
  end

  test "never encodes against another revision: a superseded group fails closed", c do
    id = group(c)

    # A new activation (an extra command) makes a new active model revision.
    ExactCommandAuthoringFixtures.activate!(c.org.organization_id, c.mission.mission_id, """
      - name: EXTRA_PING
        opcode: 99
        parameters: []
    """)

    assert [
             %{"outcome" => "unavailable", "reason" => reason, "hex" => nil},
             %{"outcome" => "unavailable"}
           ] = get_data(c, "/command-groups/#{id}/encodings")["data"]["encodings"]

    assert reason in ["revision_superseded", "revision_not_active"]

    # The brief still names the values, as JSON text, with no current value (api-ops review).
    assert %{
             "positions" => [
               %{
                 "position" => 0,
                 "briefs" => [
                   %{
                     "arguments" => [
                       %{
                         "name" => "counter",
                         "value_json" => "7",
                         "current_basis" => "unavailable"
                       }
                     ]
                   }
                   | _
                 ]
               }
               | _
             ]
           } = get_data(c, "/command-groups/#{id}/briefs")["data"]
  end

  test "the briefs name each target's spacecraft, argument values and prior requests", c do
    first = group(c)
    second = group(c)

    %{"data" => %{"positions" => positions}, "meta" => meta} =
      get_data(c, "/command-groups/#{second}/briefs")

    assert meta == %{"total" => @targets, "next_cursor" => nil}
    assert [%{"position" => 0, "briefs" => briefs}, %{"position" => 1}] = positions
    assert length(briefs) == @targets

    spacecraft = Enum.map(c.targets, & &1["spacecraft_id"])
    assert Enum.sort(Enum.map(briefs, & &1["spacecraft_id"])) == Enum.sort(spacecraft)

    for brief <- briefs do
      assert [
               %{
                 "name" => "counter",
                 "value_json" => "7",
                 "current" => nil,
                 "current_basis" => "none"
               }
             ] = brief["arguments"]

      # The first group's request to this same target is the one prior request; never released,
      # so nothing reached the spacecraft (fe-ops, #38).
      assert [%{"command_group_id" => ^first, "arguments_json" => args, "reached_target" => nil}] =
               brief["prior_requests"]

      assert Jason.decode!(args) == %{"counter" => 7}
    end
  end

  test "a brief's prior requests are the newest five of its command to its target, newest first",
       c do
    groups = for _ <- 1..7, do: group(c, 1)
    [last | older] = Enum.reverse(groups)

    %{"data" => %{"positions" => [%{"briefs" => [brief]} | _]}} =
      get_data(c, "/command-groups/#{last}/briefs")

    # Seven requests to the target, the last being this one: the five before it, newest first.
    assert Enum.map(brief["prior_requests"], & &1["command_group_id"]) == Enum.take(older, 5)
  end

  test "the briefs are paged by target and narrowed by position", c do
    id = group(c)
    path = "/command-groups/#{id}/briefs"

    %{"data" => %{"positions" => page_one}, "meta" => meta} =
      get_data(c, path <> "?limit=4&positions=1")

    assert [%{"position" => 1, "briefs" => first}] = page_one
    assert length(first) == 4
    assert meta == %{"total" => @targets, "next_cursor" => "4"}

    %{"data" => %{"positions" => page_two}, "meta" => meta} =
      get_data(c, path <> "?limit=4&positions=1&cursor=4")

    assert [%{"position" => 1, "briefs" => rest}] = page_two
    assert length(rest) == @targets - 4
    assert meta["next_cursor"] == nil

    ids = Enum.map(first ++ rest, & &1["command_request_id"])
    assert ids == Enum.uniq(ids)
  end

  test "the cost of the briefs does not grow with the targets", c do
    id = group(c)
    path = c.base <> "/command-groups/#{id}/briefs"
    # The first request of a session pays for authenticating it, as no later one does.
    c |> conn() |> get(path <> "?limit=1") |> json_response(200)

    {_one, one} = TestFixtures.count_statements(fn -> c |> conn() |> get(path <> "?limit=1") end)

    {_all, all} =
      TestFixtures.count_statements(fn -> c |> conn() |> get(path) |> json_response(200) end)

    assert one > 0
    assert all <= one + 1, "#{@targets} targets took #{all} queries; one target took #{one}"
  end

  test "another organization's or mission's group is refused", c do
    id = group(c)

    # Another organization's operator, on this mission's path.
    stranger_org = TestFixtures.persist_org!()
    stranger = TestFixtures.persist_user!(display_name: "Stranger")
    TestFixtures.grant_membership!(stranger, stranger_org, role: :organization_admin)

    for tail <- ["briefs", "encodings"] do
      conn =
        stranger |> TestFixtures.member_conn() |> get(c.base <> "/command-groups/#{id}/#{tail}")

      assert conn.status in [403, 404]
      refute conn.resp_body =~ c.targets |> hd() |> Map.fetch!("spacecraft_id")
    end

    # The same organization's other mission: the group isn't found there.
    other = TestFixtures.persist_mission!(c.org)

    for tail <- ["briefs", "encodings"] do
      assert %{"error" => %{"code" => "command_group_not_found"}} =
               c
               |> conn()
               |> get("/api/v1/missions/#{other.mission_id}/command-groups/#{id}/#{tail}")
               |> json_response(404)
    end

    # Someone who is no operator of the organization.
    outsider = TestFixtures.persist_user!(display_name: "Outsider")

    for tail <- ["briefs", "encodings"] do
      conn =
        outsider |> TestFixtures.member_conn() |> get(c.base <> "/command-groups/#{id}/#{tail}")

      assert conn.status in [401, 403, 404]
    end
  end
end

defmodule CadenceWeb.Console.Fleet.SpacecraftChannelTest do
  @moduledoc "M8: spacecraft:<mission_id>:<spacecraft_id> live point values."
  use CadenceWeb.ConnCase, async: false

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3]
  require Phoenix.ChannelTest

  alias Cadence.Fleet.ActivationGenerations
  alias Cadence.Workspace.Dashboards.RuntimeInvalidation
  alias CadenceWeb.{ConsoleSocket, MissionReadModelFixtures, Scaling}
  alias CadenceWeb.TestFixtures

  @endpoint CadenceWeb.Endpoint

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org)
    mission = TestFixtures.persist_mission!(org)
    craft = TestFixtures.persist_spacecraft!(mission, display_name: "EARENDIL-001")
    token = TestFixtures.member_session_token!(user)

    {:ok, socket} =
      Phoenix.ChannelTest.connect(ConsoleSocket, %{},
        connect_info: %{session: %{"user_session_token" => token}}
      )

    %{org: org, mission: mission, craft: craft, socket: socket}
  end

  defp topic(c, spacecraft_id \\ nil),
    do: "spacecraft:#{c.mission.mission_id}:#{spacecraft_id || c.craft.spacecraft_id}"

  defp invalidate(c),
    do:
      RuntimeInvalidation.source_watermark_changed(%{
        organization_id: c.org.organization_id,
        mission_id: c.mission.mission_id
      })

  test "an empty join selects nothing and pushes an empty first snapshot", c do
    assert {:ok, %{spacecraft_id: id}, _socket} = subscribe_and_join(c.socket, topic(c), %{})

    assert id == c.craft.spacecraft_id
    assert_push("points", %{seq: 1, samples: []}, 2_000)
  end

  test "selected points: the first push has current values, then only changes", c do
    # Ingests one HK packet for spacecraft-001 (HK.counter = 30), whose parameter the runtime has in
    # a warning (a caution).
    MissionReadModelFixtures.seed_mission_read_models(c.org.organization_id, c.mission.mission_id)

    # The points come from the active binding set's catalog.
    {:ok, _activation} =
      ActivationGenerations.record_binding_set_activation(
        c.org.organization_id,
        c.mission.mission_id,
        "read-models",
        1,
        binding_set_content_sha256: String.duplicate("0", 64)
      )

    Cadence.MonitoringPlanFixtures.alarm_state!(
      c.org.organization_id,
      c.mission.mission_id,
      "spacecraft-001",
      "HK.counter",
      "warning"
    )

    topic = "spacecraft:#{c.mission.mission_id}:spacecraft-001"

    assert {:ok, %{spacecraft_id: "spacecraft-001"}, socket} =
             subscribe_and_join(c.socket, topic, %{"point_ids" => ["HK.counter", "HK.nope"]})

    assert_push("points", %{seq: 1, samples: [sample]}, 2_000)

    assert %{point_id: "HK.counter", value_json: "30", limit_state: "caution", generation_time: _} =
             sample

    # Nothing changed: an invalidation pushes nothing.
    invalidate(c)
    refute_push("points", _payload, 1_500)

    # A new selection replies ok with nothing (QA-6402) and pushes their current values.
    ref = Phoenix.ChannelTest.push(socket, "points:set", %{"point_ids" => ["HK.counter"]})

    # The default 100 ms flaked under load (devops 11-17, seed 925505); its neighbours allow 2-3 s.
    assert_reply(ref, :ok, reply, 2_000)
    assert reply == %{}
    refute_push("points:catalog", _payload, 0)
    assert_push("points", %{seq: 2, samples: [%{point_id: "HK.counter"}]}, 3_000)
  end

  # QA-4804: the reply does not wait for the selected points' catalog, so a join with points reads
  # what a join without them reads.
  test "the join reads nothing for the points it was asked about", c do
    join = fn point_ids ->
      Scaling.channel(:join, "spacecraft", fn ->
        {:ok, _reply, joined} =
          subscribe_and_join(c.socket, topic(c), %{"point_ids" => point_ids})

        Process.unlink(joined.channel_pid)
        leave(joined)
      end)
    end

    assert join.(["HK.counter", "HK.nope"]).queries == join.([]).queries
  end

  test "join errors: another spacecraft, another organization's mission, too many points", c do
    assert {:error, %{reason: "spacecraft_not_found"}} =
             subscribe_and_join(c.socket, topic(c, "nobody"), %{})

    other_mission = TestFixtures.persist_mission!(TestFixtures.persist_org!())

    assert {:error, %{reason: "mission_not_found"}} =
             subscribe_and_join(c.socket, "spacecraft:#{other_mission.mission_id}:x", %{})

    ids = for n <- 1..201, do: "P#{n}"

    assert {:error, %{reason: "too_many_points"}} =
             subscribe_and_join(c.socket, topic(c), %{"point_ids" => ids})
  end

  describe "an invalidation scoped to spacecraft (R48b, QA-2112)" do
    setup c do
      {:ok, _reply, joined} = subscribe_and_join(c.socket, topic(c), %{})
      assert_push("points", %{seq: 1}, 2_000)
      %{pid: joined.channel_pid}
    end

    defp event(scope),
      do: {:dashboard_runtime_invalidated, %{boundary: :source_watermark_changed, scope: scope}}

    defp read_scheduled?(pid), do: :sys.get_state(pid).assigns.timer != nil

    test "one that names other spacecraft schedules no read", c do
      send(c.pid, event(%{spacecraft_ids: ["some-other-spacecraft"]}))

      refute read_scheduled?(c.pid)
    end

    test "one that names this spacecraft schedules a read", c do
      send(c.pid, event(%{spacecraft_ids: ["some-other-spacecraft", c.craft.spacecraft_id]}))

      assert read_scheduled?(c.pid)
    end

    test "one that is for every spacecraft schedules a read", c do
      send(c.pid, event(%{spacecraft_ids: :all}))

      assert read_scheduled?(c.pid)
    end

    test "one with no scope (a catalog or limit change) schedules a read", c do
      send(c.pid, {:dashboard_runtime_invalidated, %{boundary: :limit_definition_changed}})

      assert read_scheduled?(c.pid)
    end
  end
end

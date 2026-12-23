defmodule CadenceWeb.Console.Workspace.MissionChannelTest do
  use CadenceWeb.ConnCase, async: true

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3]
  require Phoenix.ChannelTest

  alias Cadence.Fleet.Configuration
  alias Cadence.Platform.ScopedReadUpdates
  alias Cadence.Workspace.Dashboards.RuntimeInvalidation
  alias CadenceWeb.Console.Telemetry.LimitTransitions
  alias CadenceWeb.Console.Workspace.MissionChannel
  alias CadenceWeb.ConsoleSocket
  alias CadenceWeb.TestFixtures

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org)
    mission = TestFixtures.persist_mission!(org)
    token = TestFixtures.member_session_token!(user)

    %{org: org, mission: mission, token: token}
  end

  defp connect_console(session) do
    Phoenix.ChannelTest.connect(ConsoleSocket, %{}, connect_info: %{session: session})
  end

  describe "connect" do
    test "accepts a valid browser session", c do
      assert {:ok, socket} = connect_console(%{"user_session_token" => c.token})
      assert ConsoleSocket.id(socket) == ConsoleSocket.id_for_session_token(c.token)
    end

    test "refuses a missing session (as when the CSRF param is invalid)" do
      assert :error = connect_console(nil)
    end

    test "refuses an unknown session token" do
      assert :error = connect_console(%{"user_session_token" => "bogus"})
    end
  end

  describe "mission:<id>" do
    setup c do
      {:ok, socket} = connect_console(%{"user_session_token" => c.token})
      %{socket: socket}
    end

    test "joins a mission the user can operate", c do
      assert {:ok, reply, _socket} =
               subscribe_and_join(c.socket, "mission:" <> c.mission.mission_id, %{})

      assert reply.mission_id == c.mission.mission_id
      assert "commanding" in reply.resources
    end

    test "refuses another organization's mission", c do
      stranger_mission = TestFixtures.persist_org!() |> TestFixtures.persist_mission!()

      assert {:error, %{reason: "mission_not_found"}} =
               subscribe_and_join(c.socket, "mission:" <> stranger_mission.mission_id, %{})
    end

    test "coalesces change notifications into one invalidate push", c do
      {:ok, _reply, _socket} =
        subscribe_and_join(c.socket, "mission:" <> c.mission.mission_id, %{})

      org_id = c.org.organization_id
      mission_id = c.mission.mission_id

      :ok = ScopedReadUpdates.publish(:commanding_changed, org_id, mission_id)
      :ok = ScopedReadUpdates.publish(:commanding_changed, org_id, mission_id)

      _counts =
        RuntimeInvalidation.catalog_revision_changed(%{
          organization_id: org_id,
          mission_id: mission_id
        })

      assert_push("invalidate", %{resources: resources}, 2_000)
      assert "commanding" in resources
      assert "catalog" in resources
      refute_push("invalidate", _payload, 700)
    end

    test "pushes alarms only when a point's limit state changes", c do
      {:ok, _reply, _socket} =
        subscribe_and_join(c.socket, "mission:" <> c.mission.mission_id, %{})

      event = %Cadence.Telemetry.Limits.Contracts.Event{
        mission_id: c.mission.mission_id,
        spacecraft_id: "sc-1",
        point_id: "vbat",
        normalized_state: :green
      }

      states = LimitTransitions.observe(event, %{})
      assert_push("invalidate", %{resources: ["alarms"]}, 2_000)

      states = LimitTransitions.observe(event, states)
      refute_push("invalidate", _payload, 700)

      _states = LimitTransitions.observe(%{event | normalized_state: :red}, states)
      assert_push("invalidate", %{resources: ["alarms"]}, 2_000)
    end

    test "an attention change invalidates attention and contacts (pass rows carry it, U32)", c do
      {:ok, _reply, _socket} =
        subscribe_and_join(c.socket, "mission:" <> c.mission.mission_id, %{})

      :ok =
        ScopedReadUpdates.publish(:attention_changed, c.org.organization_id, c.mission.mission_id)

      assert_push("invalidate", %{resources: ["attention", "contacts"]}, 2_000)
    end

    test "a data-source run change invalidates data_source_runs alone, coalesced (R93)", c do
      {:ok, %{resources: listed}, _socket} =
        subscribe_and_join(c.socket, "mission:" <> c.mission.mission_id, %{})

      assert "data_source_runs" in listed

      for _step <- 1..10 do
        :ok =
          ScopedReadUpdates.publish(
            :data_source_runs_changed,
            c.org.organization_id,
            c.mission.mission_id
          )
      end

      assert_push("invalidate", %{resources: ["data_source_runs"]}, 2_000)
      refute_push("invalidate", _payload, 700)
    end

    test "a planning setup change invalidates planning_setup alone (R113)", c do
      {:ok, %{resources: listed}, _socket} =
        subscribe_and_join(c.socket, "mission:" <> c.mission.mission_id, %{})

      assert "planning_setup" in listed

      :ok =
        ScopedReadUpdates.publish(
          :planning_setup_changed,
          c.org.organization_id,
          c.mission.mission_id
        )

      assert_push("invalidate", %{resources: ["planning_setup"]}, 2_000)
    end

    test "a protocol-anomaly write invalidates protocol_anomalies, coalesced (#1211)", c do
      {:ok, _reply, _socket} =
        subscribe_and_join(c.socket, "mission:" <> c.mission.mission_id, %{})

      assert "protocol_anomalies" in MissionChannel.resources()

      # A burst of writes (the evidence rate while a circuit is open) is one push.
      for _write <- 1..25 do
        :ok =
          ScopedReadUpdates.publish(
            :protocol_anomalies_changed,
            c.org.organization_id,
            c.mission.mission_id
          )
      end

      assert_push("invalidate", %{resources: ["protocol_anomalies"]}, 2_000)
      refute_push("invalidate", _payload, 700)
    end

    test "relays configuration changes, apply progress and runtime", c do
      {:ok, _reply, _socket} =
        subscribe_and_join(c.socket, "mission:" <> c.mission.mission_id, %{})

      org_id = c.org.organization_id
      mission_id = c.mission.mission_id

      :ok = ScopedReadUpdates.publish(:configuration_changed, org_id, mission_id)
      assert_push("invalidate", %{resources: ["configuration"]}, 2_000)

      Phoenix.PubSub.broadcast(
        Cadence.PubSub,
        Configuration.runtime_topic(org_id, mission_id),
        {:config_runtime, %{revision: 3, runtime: :not_applicable, degraded_partitions: []}}
      )

      assert_push("config_runtime", %{"revision" => 3, "runtime" => "not_applicable"}, 2_000)

      # Change-set progress arrives on the same mission topic and names its set (QA-2317).
      step = %{key: "validate", label: "Validate", state: :running, at: DateTime.utc_now()}

      Phoenix.PubSub.broadcast(
        Cadence.PubSub,
        Configuration.runtime_topic(org_id, mission_id),
        {:change_set_progress, "cs-1", step}
      )

      assert_push("change_set_progress", %{"change_set_id" => "cs-1"}, 2_000)
    end

    test "a push carries the scopes of the window: telemetry spacecraft and command groups", c do
      {:ok, _reply, joined} =
        subscribe_and_join(c.socket, "mission:" <> c.mission.mission_id, %{})

      org_id = c.org.organization_id
      mission_id = c.mission.mission_id

      # Hold the push until the whole window is in (the flush message is the window's end).
      :sys.suspend(joined.channel_pid)

      for id <- ["cg-1", "cg-2", "cg-1"] do
        :ok = ScopedReadUpdates.publish(:commanding_changed, org_id, mission_id, {:group, id})
      end

      # A change to several groups names each of them.
      :ok =
        ScopedReadUpdates.publish(
          :commanding_changed,
          org_id,
          mission_id,
          {:groups, ["cg-3", "cg-1"]}
        )

      for ids <- [["sc-2", "sc-1"], ["sc-3"]] do
        event = %{boundary: :source_watermark_changed, scope: %{spacecraft_ids: ids}}
        send(joined.channel_pid, {:dashboard_runtime_invalidated, event})
      end

      :sys.resume(joined.channel_pid)

      assert_push("invalidate", payload, 2_000)

      assert payload == %{
               resources: ["commanding", "telemetry"],
               scopes: %{
                 "commanding" => %{"command_group_ids" => ["cg-1", "cg-2", "cg-3"]},
                 "telemetry" => %{"spacecraft_ids" => ["sc-1", "sc-2", "sc-3"]}
               }
             }
    end

    test "a change that cannot say what it is about makes its resource unscoped", c do
      {:ok, _reply, joined} =
        subscribe_and_join(c.socket, "mission:" <> c.mission.mission_id, %{})

      org_id = c.org.organization_id
      mission_id = c.mission.mission_id
      :sys.suspend(joined.channel_pid)

      :ok = ScopedReadUpdates.publish(:commanding_changed, org_id, mission_id, {:group, "cg-1"})
      :ok = ScopedReadUpdates.publish(:commanding_changed, org_id, mission_id, :all)

      # A telemetry boundary that is not about particular spacecraft.
      send(
        joined.channel_pid,
        {:dashboard_runtime_invalidated,
         %{boundary: :telemetry_revision_state_changed, scope: %{spacecraft_ids: :all}}}
      )

      :sys.resume(joined.channel_pid)

      assert_push("invalidate", payload, 2_000)
      assert payload == %{resources: ["commanding", "telemetry"], scopes: %{}}
    end

    test "ignores changes to other missions", c do
      {:ok, _reply, _socket} =
        subscribe_and_join(c.socket, "mission:" <> c.mission.mission_id, %{})

      other = TestFixtures.persist_mission!(c.org)

      :ok =
        ScopedReadUpdates.publish(:commanding_changed, c.org.organization_id, other.mission_id)

      refute_push("invalidate", _payload, 800)
    end
  end
end

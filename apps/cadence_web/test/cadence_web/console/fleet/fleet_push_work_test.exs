defmodule CadenceWeb.Console.Fleet.FleetPushWorkTest do
  # R105a (QA-7301): the source diffs a read once; no socket compares rows. Not async: the source
  # reads in its own process, so the sandbox is shared.
  use CadenceWeb.ConnCase, async: false

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3, push: 3]
  require Phoenix.ChannelTest

  alias Cadence.Platform.ScopedReadUpdates
  alias Cadence.Workspace.FleetStatus
  alias CadenceWeb.Console.Fleet.FleetJSON
  alias CadenceWeb.Console.FleetSources
  alias CadenceWeb.ConsoleSocket
  alias CadenceWeb.TestFixtures

  @wait_ms 2_000
  @sockets 3

  setup do
    handler = "fleet-push-work-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach_many(
        handler,
        [
          [:cadence_web, :console, :fleet_source, :diff],
          [:cadence_web, :console, :fleet_push, :apply]
        ],
        &__MODULE__.forward/4,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  @doc false
  def forward(event, measurements, _meta, test), do: send(test, {:work, event, measurements})

  for size <- [12, 40] do
    test "#{size} spacecraft: one diff per push, no socket compares a row, and the deltas reproduce the fleet" do
      c = world(unquote(size))
      sockets = for _n <- 1..@sockets, do: join!(c.token, c.mission)
      refs = Enum.map(sockets, &Phoenix.ChannelTest.push(&1, "fleet:subscribe", %{}))
      Enum.each(refs, &assert_reply(&1, :ok, %{}))

      # The snapshots: one read, one diff of every row, and each socket sends its rows unseen.
      viewers = for _n <- 1..@sockets, do: take_push!(%{})
      assert_diffs([unquote(size)])
      assert_applies(@sockets, 0)
      assert Enum.all?(viewers, &(map_size(&1) == unquote(size)))
      assert_equivalent(viewers, c)

      # One craft is added: one read, one diff, and every socket gets the same one-row delta.
      TestFixtures.persist_spacecraft!(c.mission, display_name: "EARENDIL-NEW")

      :ok =
        ScopedReadUpdates.publish(
          :spacecraft_configuration_changed,
          c.org.organization_id,
          c.mission.mission_id
        )

      viewers = Enum.map(viewers, &take_push!(&1, 1))
      assert_diffs([unquote(size) + 1])
      assert_applies(@sockets, 0)
      assert_equivalent(viewers, c)

      # A tick is a heartbeat for each socket, and still one diff.
      send(source(c), :tick)
      viewers = Enum.map(viewers, &take_push!(&1, 0))
      assert_diffs([unquote(size) + 1])
      assert_equivalent(viewers, c)
    end
  end

  # What a socket pushed: `rows` is the viewer's rows by id after applying the push.
  defp take_push!(viewer, rows_expected \\ nil) do
    assert_push("fleet", %{layout: layout, removed: removed} = payload, @wait_ms)
    if rows_expected, do: assert(length(layout) == rows_expected)
    if payload.full, do: assert(payload.seq == 1)
    base = if payload.full, do: %{}, else: viewer
    base |> Map.drop(removed) |> Map.merge(Map.new(layout, &{&1.id, &1}))
  end

  defp assert_diffs(compared) do
    for count <- compared do
      assert_receive {:work, [:cadence_web, :console, :fleet_source, :diff],
                      %{rows_compared: ^count}},
                     @wait_ms
    end

    refute_receive {:work, [:cadence_web, :console, :fleet_source, :diff], _}, 300
  end

  defp assert_applies(sockets, compared) do
    for _n <- 1..sockets do
      assert_receive {:work, [:cadence_web, :console, :fleet_push, :apply],
                      %{rows_compared: ^compared}},
                     @wait_ms
    end

    refute_receive {:work, [:cadence_web, :console, :fleet_push, :apply], _}, 300
  end

  # The viewers' rows equal the layout rows of `FleetStatus.load/3` through `FleetJSON.mission/2`.
  defp assert_equivalent(viewers, c) do
    expected =
      c.org.organization_id
      |> FleetStatus.load(c.mission.mission_id)
      |> FleetJSON.mission(false)
      |> Map.fetch!(:spacecraft)
      |> Map.new(&{&1.id, FleetJSON.layout_row(&1)})

    for viewer <- viewers, do: assert(viewer == expected)
  end

  defp world(size) do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org)
    mission = TestFixtures.persist_mission!(org)

    for n <- 1..size,
        do: TestFixtures.persist_spacecraft!(mission, display_name: "EARENDIL-#{n}")

    %{org: org, mission: mission, token: TestFixtures.member_session_token!(user)}
  end

  defp join!(token, mission) do
    {:ok, socket} =
      Phoenix.ChannelTest.connect(ConsoleSocket, %{},
        connect_info: %{session: %{"user_session_token" => token}}
      )

    {:ok, _reply, socket} = subscribe_and_join(socket, "mission:" <> mission.mission_id, %{})
    socket
  end

  defp source(c) do
    [{pid, _value}] = Registry.lookup(FleetSources, {c.org.organization_id, c.mission.mission_id})
    pid
  end
end

defmodule CadenceWeb.Scaling.WritePathScalingTest do
  @moduledoc """
  R48a (QA-2303): one telemetry write costs the same invalidation work whether it decodes to 2 or
  20 observables. The write goes through `Storage.persist_samples/3` with a null writer, the
  facts reach a `RuntimeFactConsumer` on a private bus and cache, and the cost is counted in
  boundary invalidations (each one is two cache calls and one broadcast) through the existing
  `[:cadence, :dashboards, :runtime_invalidation, :invalidate]` event. No statements: the count is
  of calls (`Scaling.counted/1`).

  R48b (QA-2112): the same write, seen from the open spacecraft channels. A write for one
  spacecraft makes 2 or 20 channels of other spacecraft read nothing (`Scaling.channels/3`).
  """
  use CadenceWeb.ScalingCase, async: false

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3, push: 3]
  require Phoenix.ChannelTest

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Platform.EventBus
  alias Cadence.Telemetry.Storage.{CurrentValueStore, Storage}
  alias Cadence.Workspace.Dashboards.{RuntimeCache, RuntimeFactConsumer}
  alias CadenceWeb.{ConsoleSocket, ScalingWorlds}

  @boundary [:cadence, :dashboards, :runtime_invalidation, :invalidate]
  @flush [:cadence, :workspace, :runtime_invalidation, :flush]

  @store CurrentValueStore.policy(module: CurrentValueStore.ETS)

  defmodule NullWriter do
    @moduledoc false
    @behaviour Cadence.Telemetry.Storage.Storage.Writer
    @impl true
    def child_spec(_opts), do: nil
    @impl true
    def persist_envelopes(_envelopes, _opts), do: :ok
  end

  setup_all do
    previous = Application.fetch_env(:cadence_web, :spacecraft_throttle_ms)
    Application.put_env(:cadence_web, :spacecraft_throttle_ms, 0)

    ExUnit.Callbacks.on_exit(fn ->
      case previous do
        {:ok, old} -> Application.put_env(:cadence_web, :spacecraft_throttle_ms, old)
        :error -> Application.delete_env(:cadence_web, :spacecraft_throttle_ms)
      end
    end)

    %{
      channels:
        Scaling.worlds(
          fn n ->
            world = ScalingWorlds.mission(spacecraft: n + 1)
            world |> Map.put(:observables, 2) |> Map.put(:channels, n)
          end,
          sizes: {2, 20}
        ),
      observables:
        Scaling.worlds(
          fn n -> Map.put(ScalingWorlds.mission(spacecraft: 1), :observables, n) end,
          sizes: {2, 20}
        )
    }
  end

  test "WRITE telemetry scales with observables", ctx do
    start_supervised!(CurrentValueStore.child_spec(@store))

    Scaling.assert_scales(
      ctx.observables,
      [endpoint: "WRITE telemetry", quantity: :observables],
      &write/1
    )
  end

  test "WRITE telemetry spacecraft:* scales with unrelated channels", ctx do
    start_supervised!(CurrentValueStore.child_spec(@store))

    Scaling.assert_scales(
      ctx.channels,
      [endpoint: "WRITE telemetry spacecraft:*", quantity: :channels],
      &write_seen_by_channels/1
    )
  end

  # Spacecraft 1 is written; the channels are open on the others.
  defp write_seen_by_channels(world) do
    [_written | others] = world.spacecraft
    sockets = Enum.map(others, &join_channel(world, &1))
    for _socket <- sockets, do: assert_push("points", %{seq: 1}, 5_000)

    {bus, consumer} = start_write_path()
    flushed = :erlang.make_ref()
    me = self()

    :telemetry.attach(
      {__MODULE__, flushed},
      @flush,
      fn _event, _measurements, _metadata, _config -> send(me, {flushed, :flushed}) end,
      nil
    )

    cost =
      try do
        Scaling.channels(Enum.map(sockets, & &1.channel_pid), fn ->
          persist(world, bus)
          assert_receive {^flushed, :flushed}, 5_000
          :sys.get_state(consumer)
        end)
      after
        :telemetry.detach({__MODULE__, flushed})
      end

    Enum.each(sockets, fn socket ->
      Process.unlink(socket.channel_pid)
      leave(socket)
    end)

    cost
  end

  defp join_channel(world, craft) do
    {:ok, socket} =
      Phoenix.ChannelTest.connect(ConsoleSocket, %{},
        connect_info: %{session: %{"user_session_token" => world.token}}
      )

    {:ok, _reply, joined} =
      subscribe_and_join(
        socket,
        "spacecraft:#{world.mission.mission_id}:#{craft.spacecraft_id}",
        %{"point_ids" => ["R48.p1"]}
      )

    joined
  end

  defp start_write_path do
    uniq = System.unique_integer([:positive])

    bus =
      start_supervised!({EventBus, name: nil, delivery: :sync, before_notify: nil},
        id: {:bus, uniq}
      )

    cache = start_supervised!({RuntimeCache, name: nil}, id: {:cache, uniq})

    consumer =
      start_supervised!(
        {RuntimeFactConsumer,
         name: :"r48_scaling_channels_consumer_#{uniq}",
         event_bus: bus,
         runtime_cache: cache,
         enabled?: true,
         window_ms: 0},
        id: {:consumer, uniq}
      )

    {bus, consumer}
  end

  defp write(world) do
    uniq = System.unique_integer([:positive])

    bus =
      start_supervised!({EventBus, name: nil, delivery: :sync, before_notify: nil},
        id: {:bus, uniq}
      )

    cache = start_supervised!({RuntimeCache, name: nil}, id: {:cache, uniq})
    name = :"r48_scaling_consumer_#{uniq}"

    consumer =
      start_supervised!(
        {RuntimeFactConsumer,
         name: name, event_bus: bus, runtime_cache: cache, enabled?: true, window_ms: 0},
        id: {:consumer, uniq}
      )

    Scaling.counted(
      [@boundary, @flush],
      fn %{runtime_cache: server} -> server == cache end,
      fn ->
        persist(world, bus)
        :sys.get_state(consumer)
      end,
      fn boundaries -> boundaries * 3 end
    )
  end

  defp persist(world, bus) do
    policy =
      Storage.policy(
        [
          writer: NullWriter,
          realm: :flight,
          data_source_id: "managed_questdb_primary",
          binding_id: "default_flight_telemetry"
        ],
        current_value_store_policy: @store,
        event_bus: bus
      )

    craft = hd(world.spacecraft).spacecraft_id
    now = DateTime.utc_now()

    samples =
      for p <- 1..world.observables do
        %Sample{
          sample_id: "r48-#{System.unique_integer([:positive])}",
          mission_id: world.mission.mission_id,
          spacecraft_id: craft,
          point_id: "R48.p#{p}",
          point_name: "R48.p#{p}",
          packet_definition_id: "packet-r48",
          packet_definition_version: 1,
          packet_id: "packet-r48",
          evidence_id: nil,
          raw_value: p,
          engineering_value: p,
          quality_state: :good,
          generation_time: now,
          receipt_time: now,
          provenance: %{}
        }
      end

    :ok =
      Storage.persist_samples(policy, samples,
        organization_id: world.org.organization_id,
        publish_facts?: true
      )
  end
end

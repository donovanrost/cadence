defmodule Cadence.MissionRuntime.ProviderAdapters.TCPSocketConnectionStateTest do
  use Cadence.DataCase, async: false

  alias Ecto.Adapters.SQL.Sandbox

  alias Cadence.Boundary.Ids
  alias Cadence.Platform.ObservableIntervals
  alias Cadence.Platform.OperationalEvents

  alias Cadence.MissionRuntime.ProviderAdapters.TCPSocket.{
    ConnectionState,
    ConnectionStateSupervisor,
    ConnectionStateWriter
  }

  test "refusals, quiet periods, and resumed reads record only state transitions" do
    org = Ids.new("tcp-state-org")
    mission = Ids.new("tcp-state-mission")
    persist_mission_scope(org, mission)
    writer = Process.whereis(ConnectionStateWriter)
    assert :ok = Sandbox.allow(Repo, self(), writer)

    observation =
      ConnectionState.new(
        organization_id: org,
        mission_id: mission,
        realized_contact_id: "tcp-contact",
        scheduled_contact_id: "tcp-pass",
        provider_binding_metadata: %{"materialized_from_transport_id" => "tcp-transport"},
        observe_connection_state?: true
      )

    waiting = %{
      connection_observation: observation,
      direction: :downlink,
      quiet_connection_ms: 20,
      reads_paused?: false,
      socket: nil
    }

    connected =
      waiting
      |> ConnectionState.transition(:connecting)
      |> tap(&flush/1)
      |> ConnectionState.refused()
      |> ConnectionState.refused()
      |> tap(&flush/1)
      |> Map.put(:socket, :open)
      |> ConnectionState.connected()
      |> ConnectionState.refused()
      |> tap(&flush/1)

    # The first timer is canceled while reads are paused. Its message can still arrive.
    canceled_ref = connected.connection_observation.quiet_check
    paused = ConnectionState.reads_paused(%{connected | reads_paused?: true}, true)
    assert ConnectionState.quiet_check(paused, canceled_ref) == paused

    resumed = ConnectionState.reads_paused(%{paused | reads_paused?: false}, false)
    active_ref = resumed.connection_observation.quiet_check
    assert_receive {:timeout, ^active_ref, :tcp_connection_quiet}, 1_000

    resumed
    |> ConnectionState.quiet_check(active_ref)
    |> tap(&flush/1)
    |> ConnectionState.activity(%{bytes_received: 1})
    |> ConnectionState.activity(%{bytes_received: 1})
    |> tap(&flush/1)
    |> ConnectionState.disconnected("socket_closed")
    |> ConnectionState.disconnected("provider_stopped")
    |> flush()

    intervals =
      ObservableIntervals.connection_state_intervals(org, mission, transport_id: "tcp-transport")

    assert Enum.map(intervals, & &1.payload["connection_state"]) ==
             ~w(connecting degraded connected degraded connected disconnected)

    assert Enum.all?(intervals, &(&1.payload["scheduled_contact_id"] == "tcp-pass"))
  end

  test "a full writer coalesces by transport and protects the disconnect slot" do
    org = Ids.new("tcp-writer-org")
    mission = Ids.new("tcp-writer-mission")
    persist_mission_scope(org, mission)
    name = __MODULE__.LimitedWriter
    start_supervised!({ConnectionStateSupervisor, name: name, max_pending: 1})
    writer = Process.whereis(name)
    assert :ok = Sandbox.allow(Repo, self(), writer)

    handler = make_ref()

    :ok =
      :telemetry.attach(
        handler,
        ConnectionStateWriter.drop_event(),
        fn _event, measurements, metadata, owner ->
          if self() == owner, do: send(owner, {:connection_state_dropped, measurements, metadata})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    waiting = snapshot(org, mission, "tcp-transport", :connecting)
    connected = snapshot(org, mission, "tcp-transport", :connected)
    disconnected = snapshot(org, mission, "tcp-transport", :disconnected)
    reconnected = snapshot(org, mission, "tcp-transport", :connected)
    overflow = snapshot(org, mission, "other-transport", :connecting)
    closed = snapshot(org, mission, "other-transport", :disconnected)

    :ok = :sys.suspend(writer)

    try do
      assert :ok = ConnectionStateWriter.submit(waiting, name)
      assert :ok = ConnectionStateWriter.submit(connected, name)
      assert_receive {:connection_state_dropped, %{count: 1}, %{reason: :coalesced}}
      assert :ok = ConnectionStateWriter.submit(disconnected, name)
      assert :ok = ConnectionStateWriter.submit(reconnected, name)
      assert_receive {:connection_state_dropped, %{count: 1}, %{reason: :coalesced}}
      assert :dropped = ConnectionStateWriter.submit(overflow, name)
      assert_receive {:connection_state_dropped, %{count: 1}, %{reason: :queue_full}}
      assert :ok = ConnectionStateWriter.submit(closed, name)
      assert ObservableIntervals.connection_state_intervals(org, mission, []) == []
    after
      :ok = :sys.resume(writer)
    end

    assert :ok = ConnectionStateWriter.flush(reconnected, name)
    assert :ok = ConnectionStateWriter.flush(closed, name)

    assert [disconnected_interval, connected_interval] =
             ObservableIntervals.connection_state_intervals(org, mission,
               transport_id: "tcp-transport"
             )

    assert disconnected_interval.payload["connection_state"] == "disconnected"
    assert disconnected_interval.ends_at == connected_interval.starts_at
    assert connected_interval.payload["connection_state"] == "connected"

    assert [closed_interval] =
             ObservableIntervals.connection_state_intervals(org, mission,
               transport_id: "other-transport"
             )

    assert closed_interval.payload["connection_state"] == "disconnected"

    assert {:ok, disconnected_event} =
             OperationalEvents.fetch_event(org, mission, disconnected_interval.source_event_id)

    assert {:ok, closed_event} =
             OperationalEvents.fetch_event(org, mission, closed_interval.source_event_id)

    assert disconnected_event.metadata["omitted"] == %{"coalesced" => 2}
    assert closed_event.metadata["omitted"] == %{"queue_full" => 1}
  end

  test "a failed disconnect write remains pending for a later flush" do
    org = Ids.new("tcp-writer-org")
    mission = Ids.new("tcp-writer-mission")
    persist_mission_scope(org, mission)
    name = __MODULE__.RetryWriter
    start_supervised!({ConnectionStateSupervisor, name: name})
    writer = Process.whereis(name)
    closed = snapshot(org, mission, "tcp-transport", :disconnected)

    # The writer cannot reach this transaction until explicitly allowed.
    assert :ok = ConnectionStateWriter.submit(closed, name)
    assert :deferred = ConnectionStateWriter.flush(closed, name)
    assert ObservableIntervals.connection_state_intervals(org, mission, []) == []

    assert :ok = Sandbox.allow(Repo, self(), writer)
    assert :ok = ConnectionStateWriter.flush(closed, name)
    assert [interval] = ObservableIntervals.connection_state_intervals(org, mission, [])
    assert interval.starts_at == closed.observed_at
    assert interval.payload["connection_state"] == "disconnected"
  end

  test "a queued disconnect closes the interval after the writer is killed" do
    org = Ids.new("tcp-writer-org")
    mission = Ids.new("tcp-writer-mission")
    persist_mission_scope(org, mission)
    name = __MODULE__.RestartedWriter
    supervisor = start_supervised!({ConnectionStateSupervisor, name: name})
    writer = Process.whereis(name)
    assert :ok = Sandbox.allow(Repo, self(), writer)

    handler = make_ref()

    :ok =
      :telemetry.attach(
        handler,
        ConnectionStateWriter.drop_event(),
        fn _event, measurements, metadata, owner ->
          if self() == owner, do: send(owner, {:connection_state_dropped, measurements, metadata})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    connected = snapshot(org, mission, "tcp-transport", :connected)
    assert :ok = ConnectionStateWriter.submit(connected, name)
    assert :ok = ConnectionStateWriter.flush(connected, name)

    closed = snapshot(org, mission, "tcp-transport", :disconnected)
    :ok = :sys.suspend(writer)
    :ok = :sys.suspend(supervisor)

    try do
      assert :ok = ConnectionStateWriter.submit(closed, name)
      assert [%{ends_at: nil}] = ObservableIntervals.connection_state_intervals(org, mission, [])

      monitor = Process.monitor(writer)
      Process.exit(writer, :kill)
      assert_receive {:DOWN, ^monitor, :process, ^writer, :killed}, 1_000

      assert :dropped = ConnectionStateWriter.submit(connected, name)
      assert_receive {:connection_state_dropped, %{count: 1}, %{reason: :writer_unavailable}}
    after
      :ok = :sys.resume(supervisor)
    end

    assert eventually(fn -> is_pid(Process.whereis(name)) end)
    replacement = Process.whereis(name)
    refute replacement == writer
    assert :ok = Sandbox.allow(Repo, self(), replacement)

    assert eventually(fn ->
             case ObservableIntervals.connection_state_intervals(org, mission, []) do
               [opened, ended] ->
                 opened.ends_at == closed.observed_at and ended.starts_at == closed.observed_at and
                   ended.payload["connection_state"] == "disconnected"

               _intervals ->
                 false
             end
           end)
  end

  test "a disconnect in flight is retried with the same event identity" do
    org = Ids.new("tcp-writer-org")
    mission = Ids.new("tcp-writer-mission")
    persist_mission_scope(org, mission)
    name = __MODULE__.InFlightWriter
    start_supervised!({ConnectionStateSupervisor, name: name})
    writer = Process.whereis(name)
    assert :ok = Sandbox.allow(Repo, self(), writer)

    handler = make_ref()
    parent = self()

    :ok =
      :telemetry.attach(
        handler,
        [:cadence, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == Process.whereis(name) and metadata.source == "operational_events" do
            send(parent, {:event_written, self()})

            if self() == writer do
              # Stop after the insert and before the writer acknowledges the queue entry.
              receive do
                :release -> :ok
              after
                5_000 -> :ok
              end
            end
          end
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    closed = snapshot(org, mission, "tcp-transport", :disconnected)
    assert :ok = ConnectionStateWriter.submit(closed, name)
    assert_receive {:event_written, ^writer}, 1_000

    monitor = Process.monitor(writer)
    Process.exit(writer, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^writer, :killed}, 1_000

    assert eventually(fn -> is_pid(Process.whereis(name)) end)
    replacement = Process.whereis(name)
    assert :ok = Sandbox.allow(Repo, self(), replacement)
    assert_receive {:event_written, ^replacement}, 2_000
    assert :ok = ConnectionStateWriter.flush(closed, name)

    assert [interval] = ObservableIntervals.connection_state_intervals(org, mission, [])
    assert interval.payload["connection_state"] == "disconnected"
    assert interval.starts_at == closed.observed_at
  end

  defp flush(state), do: assert(:ok = ConnectionState.flush(state))

  defp eventually(fun, attempts \\ 100)
  defp eventually(fun, 0), do: fun.()

  defp eventually(fun, attempts) do
    if fun.() do
      true
    else
      Process.sleep(20)
      eventually(fun, attempts - 1)
    end
  end

  defp snapshot(org, mission, transport_id, status) do
    %{
      snapshot_id: Ids.new("connection_snapshot"),
      observable_id: "comms.transport.connection_state",
      organization_id: org,
      mission_id: mission,
      resource_id: transport_id,
      transport_id: transport_id,
      connection_state: status,
      observed_at: DateTime.utc_now()
    }
  end
end

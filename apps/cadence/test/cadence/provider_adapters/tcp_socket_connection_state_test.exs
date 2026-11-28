defmodule Cadence.ProviderAdapters.TCPSocketConnectionStateTest do
  use Cadence.DataCase, async: false

  alias Ecto.Adapters.SQL.Sandbox

  alias Cadence.Ids
  alias Cadence.OperationalEvents
  alias Cadence.ProviderAdapters.TCPSocket.{ConnectionState, ConnectionStateWriter}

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
      OperationalEvents.connection_state_intervals(org, mission, transport_id: "tcp-transport")

    assert Enum.map(intervals, & &1.payload["connection_state"]) ==
             ~w(connecting degraded connected degraded connected disconnected)

    assert Enum.all?(intervals, &(&1.payload["scheduled_contact_id"] == "tcp-pass"))
  end

  test "a full writer coalesces by transport and protects the disconnect slot" do
    org = Ids.new("tcp-writer-org")
    mission = Ids.new("tcp-writer-mission")
    persist_mission_scope(org, mission)
    name = __MODULE__.LimitedWriter
    writer = start_supervised!({ConnectionStateWriter, name: name, max_pending: 1})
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
      assert OperationalEvents.connection_state_intervals(org, mission, []) == []
    after
      :ok = :sys.resume(writer)
    end

    assert :ok = ConnectionStateWriter.flush(reconnected, name)
    assert :ok = ConnectionStateWriter.flush(closed, name)

    assert [disconnected_interval, connected_interval] =
             OperationalEvents.connection_state_intervals(org, mission,
               transport_id: "tcp-transport"
             )

    assert disconnected_interval.payload["connection_state"] == "disconnected"
    assert disconnected_interval.ends_at == connected_interval.starts_at
    assert connected_interval.payload["connection_state"] == "connected"

    assert [closed_interval] =
             OperationalEvents.connection_state_intervals(org, mission,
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
    writer = start_supervised!({ConnectionStateWriter, name: name})
    closed = snapshot(org, mission, "tcp-transport", :disconnected)

    # The writer cannot reach this transaction until explicitly allowed.
    assert :ok = ConnectionStateWriter.submit(closed, name)
    assert :deferred = ConnectionStateWriter.flush(closed, name)
    assert OperationalEvents.connection_state_intervals(org, mission, []) == []

    assert :ok = Sandbox.allow(Repo, self(), writer)
    assert :ok = ConnectionStateWriter.flush(closed, name)
    assert [interval] = OperationalEvents.connection_state_intervals(org, mission, [])
    assert interval.starts_at == closed.observed_at
    assert interval.payload["connection_state"] == "disconnected"
  end

  defp flush(state), do: assert(:ok = ConnectionState.flush(state))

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

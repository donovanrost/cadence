defmodule Cadence.ProviderAdapters.TCPSocketConnectionStateTest do
  use Cadence.DataCase, async: true

  alias Cadence.Ids
  alias Cadence.OperationalEvents
  alias Cadence.ProviderAdapters.TCPSocket.ConnectionState

  test "refusals, quiet periods, and resumed reads record only state transitions" do
    org = Ids.new("tcp-state-org")
    mission = Ids.new("tcp-state-mission")
    persist_mission_scope(org, mission)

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
      |> ConnectionState.refused()
      |> ConnectionState.refused()
      |> Map.put(:socket, :open)
      |> ConnectionState.connected()
      |> ConnectionState.refused()

    # The first timer is canceled while reads are paused. Its message can still arrive.
    canceled_ref = connected.connection_observation.quiet_check
    paused = ConnectionState.reads_paused(%{connected | reads_paused?: true}, true)
    assert ConnectionState.quiet_check(paused, canceled_ref) == paused

    resumed = ConnectionState.reads_paused(%{paused | reads_paused?: false}, false)
    active_ref = resumed.connection_observation.quiet_check
    assert_receive {:timeout, ^active_ref, :tcp_connection_quiet}, 1_000

    resumed
    |> ConnectionState.quiet_check(active_ref)
    |> ConnectionState.activity(%{bytes_received: 1})
    |> ConnectionState.activity(%{bytes_received: 1})
    |> ConnectionState.disconnected("socket_closed")
    |> ConnectionState.disconnected("provider_stopped")

    intervals =
      OperationalEvents.connection_state_intervals(org, mission, transport_id: "tcp-transport")

    assert Enum.map(intervals, & &1.payload["connection_state"]) ==
             ~w(connecting degraded connected degraded connected disconnected)

    assert Enum.all?(intervals, &(&1.payload["scheduled_contact_id"] == "tcp-pass"))
  end
end

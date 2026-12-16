defmodule Cadence.MissionRuntime.Capabilities.BuiltIns do
  @moduledoc """
  The runtime plug-in of the capability families the engine itself ships: CFDP receive, the
  packet counter and the heartbeat monitor.
  """

  @behaviour Cadence.MissionRuntime.Engine.Contracts.Plugin

  alias Cadence.MissionRuntime.Capabilities.ManagedApplications.{CFDPReceive, PacketCounter}
  alias Cadence.MissionRuntime.Capabilities.TransportExtensions.HeartbeatMonitor

  @impl true
  def families do
    %{
      cfdp_receive: CFDPReceive,
      packet_counter: PacketCounter,
      heartbeat_monitor: HeartbeatMonitor
    }
  end
end

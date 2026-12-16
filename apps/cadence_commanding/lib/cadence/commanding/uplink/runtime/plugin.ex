defmodule Cadence.Commanding.Uplink.Runtime.Plugin do
  @moduledoc """
  Commanding's plug-in of the Mission runtime: the COP-1 uplink gateway family. The generic
  session-checkpoint machinery stays the engine's (ADR-026, COP-1 question: the gateway is
  Commanding's, the checkpoint envelope is the runtime's).
  """

  @behaviour Cadence.MissionRuntime.Engine.Contracts.Plugin

  alias Cadence.Commanding.Uplink.Runtime.UplinkGateway

  @impl true
  def families, do: %{uplink_gateway: UplinkGateway}
end

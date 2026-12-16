defmodule Cadence.GroundNetwork.Application do
  @moduledoc """
  The Ground network area's OTP application (ADR-026 section 3, X0 design 5.3): it checks the
  provider outbound allowlist, then starts `Cadence.GroundNetwork.Supervisor` from the area's own
  `Cadence.GroundNetwork.Composition`, after `:cadence_platform`, the Mission runtime, Models and
  Fleet and before any area that runs processes inside a mission.

  A malformed or too-wide allowlist stops the node here, not on each call. The application knows
  nothing above it.
  """

  use Application

  alias Cadence.GroundNetwork.Composition
  alias Cadence.GroundNetwork.Supervisor, as: GroundNetworkSupervisor

  @impl true
  def start(_type, _args) do
    :ok = GroundNetworkSupervisor.boot_check!()
    GroundNetworkSupervisor.start_link(composition: Composition.from_application())
  end
end

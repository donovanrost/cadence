defmodule Cadence.MissionRuntime.Application do
  @moduledoc """
  The Mission runtime's OTP application (ADR-026 section 3, X0 design 5.3): it starts
  `Cadence.MissionRuntime.Supervisor` from the area's own `Cadence.MissionRuntime.Composition`, after
  `:cadence_platform` and before any area or layer that builds on it.

  The application knows nothing above it. The runtime plug-ins of other areas run their processes
  under its supervisor (`config :cadence_mission_runtime, :runtime_plugins`); Control and Reads build
  their own supervisors from the values the root composition passes them, and the root stops Control
  and closes the runtime's admission in its drain callback (`Cadence.Application`).
  """

  use Application

  alias Cadence.MissionRuntime.Composition
  alias Cadence.MissionRuntime.Supervisor

  @impl true
  def start(_type, _args) do
    Supervisor.start_link(composition: Composition.from_application())
  end
end

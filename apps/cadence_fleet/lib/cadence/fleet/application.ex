defmodule Cadence.Fleet.Application do
  @moduledoc """
  The Fleet area's OTP application (ADR-026 section 3, X0 design 5.3): it starts
  `Cadence.Fleet.Supervisor` (the registry every per-mission process registers in and the mission
  supervisor) from the area's own `Cadence.Fleet.Supervisor.Composition`, after `:cadence_platform`,
  the Mission runtime and Models and before any area or layer that runs processes inside a mission.

  The application knows nothing above it. The processes other areas run in each mission's control
  tree register themselves (`config :cadence_fleet, :mission_processes`, in the root's composition
  block). Mission recovery is not started here: the root starts it after every area's processes
  (`Cadence.Application`), so a recovered mission finds them running.
  """

  use Application

  alias Cadence.Fleet.Supervisor
  alias Cadence.Fleet.Supervisor.Composition

  @impl true
  def start(_type, _args) do
    Supervisor.start_link(
      composition: Composition.from_application(),
      mission_runtime_opts: Supervisor.mission_runtime_opts()
    )
  end
end

defmodule Cadence.DataConnections.Application do
  @moduledoc """
  The Data connections area's OTP application (ADR-026 section 3, X0 design 5.3): it starts
  `Cadence.DataConnections.Supervisor` (the data source probe scheduler, when it is enabled) from
  the area's own `Cadence.DataConnections.Composition`, after `:cadence_platform` and the Mission
  runtime and before any area that runs processes inside a mission.

  The application knows nothing above it. The default managed sources are created by the root's
  post-start step (`Cadence.DataConnections.DataSources.ensure_default_managed_sources!/0`).
  """

  use Application

  alias Cadence.DataConnections.Composition
  alias Cadence.DataConnections.Supervisor, as: DataConnectionsSupervisor

  @impl true
  def start(_type, _args) do
    DataConnectionsSupervisor.start_link(composition: Composition.from_application())
  end
end

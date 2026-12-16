defmodule Cadence.Workspace.Application do
  @moduledoc """
  The Reads layer's OTP application (ADR-025 section 2, S0 design 2.2): it starts
  `Cadence.Workspace.Supervisor` and `Cadence.Workspace.Dashboards.Supervisor`, after
  `:cadence_platform`, `:cadence_management`, `:cadence_data` and `:cadence_control` and before the
  composition root.

  The caches the screens read are the areas' own: the history store's receipts and the point
  parameters are `Cadence.Telemetry.Application`'s, the per-revision plan cache the Models
  area's. Both supervisors are built from the layer's own `Cadence.Workspace.Composition`, captured
  from application config.
  """

  use Application

  alias Cadence.Workspace.Composition

  @supervisor Cadence.Reads.ApplicationSupervisor

  @impl true
  def start(_type, _args) do
    composition = Composition.from_application()

    children = [
      {Cadence.Workspace.Supervisor, composition: composition},
      {Cadence.Workspace.Dashboards.Supervisor,
       Composition.dashboards_supervisor_opts(composition)}
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: @supervisor)
  end
end

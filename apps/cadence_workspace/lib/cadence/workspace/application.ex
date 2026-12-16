defmodule Cadence.Workspace.Application do
  @moduledoc """
  The Workspace area's OTP application: it starts `Cadence.Workspace.Supervisor` (the projection
  fact consumers and the mission-health sampler) and `Cadence.Workspace.Dashboards.Supervisor`
  (the dashboards' cache, breaker and fact consumer), in that order, after every area below it
  and before the composition root.

  The caches the screens read are the areas' own: the history store's receipts and the point
  parameters are `Cadence.Telemetry.Application`'s, the per-revision plan cache the Models
  area's. Both supervisors are built from the area's own `Cadence.Workspace.Composition`,
  captured from application config.
  """

  use Application

  alias Cadence.Workspace.Composition

  @supervisor Cadence.Workspace.ApplicationSupervisor

  @impl true
  def start(_type, _args) do
    composition = Composition.from_application()

    children = [
      {Cadence.Workspace.Supervisor, composition: composition},
      {Cadence.Workspace.Dashboards.Supervisor, dashboards_supervisor_opts(composition)}
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: @supervisor)
  end

  # The dashboards supervisor takes explicit options (it sits below the composition): its name,
  # the dashboards' runtime composition, the event bus and the runtime fact consumer's options.
  defp dashboards_supervisor_opts(%Composition{} = composition) do
    [
      name: composition.dashboards_supervisor_name,
      runtime: composition.dashboard_runtime_composition,
      event_bus: composition.event_bus,
      fact_consumer_opts: composition.dashboard_runtime_fact_consumer_opts
    ]
  end
end

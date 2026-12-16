defmodule Cadence.Models.Application do
  @moduledoc """
  The Models area's OTP application: it starts `Cadence.Models.RevisionPlans`, the one per-node
  cache of what a revision's compiled plans yield, after `:cadence_platform` and before every app
  that reads it (the screens, the dashboards, the monitoring and derived-point views).

  The area owns no other process. The cache only reads; without it a reader builds each time.
  """

  use Application

  @supervisor Cadence.Models.ApplicationSupervisor

  @impl true
  def start(_type, _args) do
    children = [
      # The per-revision cache of the monitoring plan, what it monitors and the derived points (#1228).
      Cadence.Models.RevisionPlans
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: @supervisor)
  end
end

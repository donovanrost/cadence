defmodule Cadence.Reads.Application do
  @moduledoc """
  The Reads layer's OTP application (ADR-025 section 2, S0 design 2.2): it starts the layer's two
  caches, `Cadence.Reads.Supervisor` and `Cadence.Reads.Dashboards.Supervisor`, after
  `:cadence_platform`, `:cadence_management`, `:cadence_data` and `:cadence_control` and before the
  composition root.

  The caches (the history store's receipts, the point parameters) only read; the per-revision plan
  cache is the Models area's (`Cadence.Models.Application`). They start before the two supervisors, in the order they started under the root
  application's supervisor. Both supervisors are built from the layer's own
  `Cadence.Reads.Composition`, captured from application config.
  """

  use Application

  alias Cadence.Reads.Composition

  @supervisor Cadence.Reads.ApplicationSupervisor

  @impl true
  def start(_type, _args) do
    composition = Composition.from_application()

    children = [
      # The reads' cache of the history store's receipts (Fleet, a spacecraft's points).
      Cadence.Reads.DurableReceiptCache,
      # The reads' one per-revision cache of what the compiled plans yield: the monitoring plan,
      # what it monitors, the derived points (#1228).
      Cadence.Models.RevisionPlans,
      Cadence.Reads.PointParameters,
      {Cadence.Reads.Supervisor, composition: composition},
      {Cadence.Reads.Dashboards.Supervisor, composition: composition}
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: @supervisor)
  end
end

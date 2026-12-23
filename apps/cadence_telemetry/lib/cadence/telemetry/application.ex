defmodule Cadence.Telemetry.Application do
  @moduledoc """
  The Telemetry area's OTP application: it starts the three per-node caches the telemetry screens
  read, `Cadence.Telemetry.DurableReceiptCache` (the history store's receipts),
  `Cadence.Telemetry.PacketPoints` (the packet points of a binding-set generation) and
  `Cadence.Telemetry.PointParameters` (the point parameters of a revision), in that order, after
  `:cadence_platform`, the Mission runtime and Models and before every app that reads them (the
  screens, the dashboards).

  The area's other processes (the storage, limit and alarm sinks, the semantics runtime, the
  derived-telemetry evaluators) are children of its runtime plug-ins, started under
  `Cadence.MissionRuntime.Supervisor`; the area has no supervisor of its own. All three caches only
  read: without one a reader asks the store each time.
  """

  use Application

  @supervisor Cadence.Telemetry.ApplicationSupervisor

  @impl true
  def start(_type, _args) do
    children = [
      # The reads' cache of the history store's receipts (Fleet, a spacecraft's points).
      Cadence.Telemetry.DurableReceiptCache,
      Cadence.Telemetry.PacketPoints,
      Cadence.Telemetry.PointParameters
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: @supervisor)
  end
end

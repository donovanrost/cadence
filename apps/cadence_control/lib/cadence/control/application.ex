defmodule Cadence.Control.Application do
  @moduledoc """
  The Control layer's OTP application (ADR-025 section 2, S0 design 2.2): it starts
  `Cadence.Control.Supervisor` (Control's root, which starts the five area supervisors from the
  areas' own compositions) and Ground network's two maintenance sweepers, after
  `:cadence_platform`, `:cadence_management` and `:cadence_data` and before any layer above.

  The application knows no layer above it. A malformed or too-wide provider outbound allowlist
  stops the node here, not on each call. The sweepers (the daily predicted-pass extension, #891,
  and the retry sweep for failed ephemeris uploads, #968) enqueue durable jobs and start after
  Control's root, as they did under the root application's supervisor. The root application
  drains Control's area supervisors in reverse start order before it closes Data's admission
  (`Cadence.RootComposition.drain_order/1`).
  """

  use Application

  alias Cadence.Control.GroundNetworkSupervisor

  @supervisor Cadence.Control.ApplicationSupervisor

  @impl true
  def start(_type, _args) do
    :ok = GroundNetworkSupervisor.boot_check!()

    control_supervisor_opts = Application.get_env(:cadence_control, :control_supervisor, [])

    children =
      [{Cadence.Control.Supervisor, control_supervisor_opts}] ++
        GroundNetworkSupervisor.maintenance_children()

    Supervisor.start_link(children, strategy: :one_for_one, name: @supervisor)
  end
end

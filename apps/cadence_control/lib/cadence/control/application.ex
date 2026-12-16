defmodule Cadence.Control.Application do
  @moduledoc """
  The Control layer's OTP application (ADR-025 section 2, S0 design 2.2): it starts
  `Cadence.Control.Supervisor` (Control's root, which starts the Contacts and Commanding
  supervisors from the areas' own compositions) after `:cadence_platform`, `:cadence_fleet`,
  `:cadence_ground_network`, `:cadence_management` and `:cadence_data` and before any layer above.

  The application knows no layer above it. The root application drains Control's area
  supervisors in reverse start order before it closes Data's admission
  (`Cadence.RootComposition.drain_order/1`).
  """

  use Application

  @supervisor Cadence.Control.ApplicationSupervisor

  @impl true
  def start(_type, _args) do
    Supervisor.start_link([Cadence.Control.Supervisor], strategy: :one_for_one, name: @supervisor)
  end
end

defmodule Cadence.Commanding.Application do
  @moduledoc """
  The Commanding area's OTP application (ADR-026 section 3, X0 design 5.3): it starts
  `Cadence.Commanding.Supervisor` from the area's own `Cadence.Commanding.Composition`, under a
  supervisor of its own, after `:cadence_platform`, the Mission runtime, Fleet, Ground network,
  Contacts and Telemetry and before Control's root and the Reads layer.

  The area's supervisor sits one level below the application's, so the drain can stop the whole
  area by its child id (`Cadence.RootComposition.drain_order/1`, `supervisor_name/0`). The
  application knows nothing above it.
  """

  use Application

  alias Cadence.Commanding.Composition
  alias Cadence.Commanding.Supervisor, as: CommandingSupervisor

  @supervisor Cadence.Commanding.ApplicationSupervisor

  @doc "The name the application's supervisor registers under; the drain stops the area through it."
  @spec supervisor_name() :: atom()
  def supervisor_name, do: @supervisor

  @impl true
  def start(_type, _args) do
    Supervisor.start_link([{CommandingSupervisor, composition: Composition.from_application()}],
      strategy: :one_for_one,
      name: @supervisor
    )
  end
end

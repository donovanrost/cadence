defmodule Cadence.Contacts.Application do
  @moduledoc """
  The Contacts area's OTP application (ADR-026 section 3, X0 design 5.3): it starts
  `Cadence.Contacts.Supervisor` from the area's own `Cadence.Contacts.Composition`, under a
  supervisor of its own, after `:cadence_platform`, the Mission runtime, Fleet, Data connections
  and Ground network and before Commanding's processes.

  The area's supervisor sits one level below the application's, so the drain can stop the whole
  area by its child id (`Cadence.RootComposition.drain_order/1`, `supervisor_name/0`). The
  application knows nothing above it.
  """

  use Application

  alias Cadence.Contacts.Composition
  alias Cadence.Contacts.Supervisor, as: ContactsSupervisor

  @supervisor Cadence.Contacts.ApplicationSupervisor

  @doc "The name the application's supervisor registers under; the drain stops the area through it."
  @spec supervisor_name() :: atom()
  def supervisor_name, do: @supervisor

  @impl true
  def start(_type, _args) do
    Supervisor.start_link([{ContactsSupervisor, composition: Composition.from_application()}],
      strategy: :one_for_one,
      name: @supervisor
    )
  end
end

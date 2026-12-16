defmodule Cadence.GroundNetwork.DeliveryListeners.MissionProcess do
  @moduledoc """
  The delivery listeners as a mission process: one reconciler per mission that keeps the running
  listeners' authorizations current. Registered in `config :cadence_fleet, :mission_processes`;
  options come from the mission supervisor's `:delivery_listener_opts`. It has nothing to settle.
  """

  @behaviour Cadence.Fleet.MissionControl.Contracts.MissionProcess

  alias Cadence.GroundNetwork.DeliveryListeners

  @impl true
  def key, do: :delivery_listeners

  @impl true
  def child_spec(mission_id, ctx) do
    {DeliveryListeners,
     ctx.runtime_opts
     |> Keyword.get(:delivery_listener_opts, [])
     |> Keyword.merge(
       mission_id: mission_id,
       process_namespace: ctx.process_namespace,
       runtime_process_namespace: ctx.runtime_process_namespace
     )}
  end
end

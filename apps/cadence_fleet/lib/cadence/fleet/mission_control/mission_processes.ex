defmodule Cadence.Fleet.MissionControl.MissionProcesses do
  @moduledoc """
  The registered mission processes (`config :cadence_control, :mission_processes`, a list of
  modules implementing `Cadence.Fleet.MissionControl.Contracts.MissionProcess`, in start order) and the
  calls that start and settle them. The mission supervisor and `Cadence.Fleet.MissionControl` use this
  instead of naming an implementation.
  """

  alias Cadence.Fleet.MissionControl.Contracts.MissionProcess

  @doc "The registered modules, in registration order."
  @spec all() :: [module()]
  def all do
    modules = Application.get_env(:cadence_control, :mission_processes, [])

    Enum.each(modules, fn module ->
      unless Code.ensure_loaded?(module) do
        raise ArgumentError, "mission process #{inspect(module)} is not a loaded module"
      end
    end)

    modules
  end

  @doc "The children of one mission, in registration order; a disabled process contributes none."
  @spec children(binary(), MissionProcess.ctx()) :: [Supervisor.child_spec() | tuple()]
  def children(mission_id, ctx) do
    all()
    |> Enum.map(& &1.child_spec(mission_id, ctx))
    |> Enum.reject(&is_nil/1)
  end

  @doc """
  What every process that waits reports, by its key. Stops at the first error, in registration
  order.
  """
  @spec await_settled(MissionProcess.settle_ctx(), binary()) :: {:ok, map()} | {:error, term()}
  def await_settled(ctx, mission_id) do
    all()
    |> Enum.filter(&function_exported?(&1, :await_settled, 2))
    |> Enum.reduce_while({:ok, %{}}, fn module, {:ok, settled} ->
      case module.await_settled(ctx, mission_id) do
        {:ok, result} -> {:cont, {:ok, Map.put(settled, module.key(), result)}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end
end

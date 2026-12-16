defmodule Cadence.Fleet.MissionControl.GenerationObservers do
  @moduledoc """
  The configured generation observers (`config :cadence_control, :generation_observers`, a list of
  modules implementing `Cadence.Fleet.MissionControl.Contracts.GenerationObserver`) and the call that
  tells them a generation was applied. The reconciler uses this instead of naming an observer.
  """

  alias Cadence.Fleet.MissionControl.Contracts.GenerationObserver

  @doc "The configured observer modules, in their configured order."
  @spec all() :: [module()]
  def all do
    observers = Application.get_env(:cadence_control, :generation_observers, [])

    Enum.each(observers, fn observer ->
      unless Code.ensure_loaded?(observer) do
        raise ArgumentError, "generation observer #{inspect(observer)} is not a loaded module"
      end
    end)

    observers
  end

  @doc "Tells every observer, in order, that a generation was applied."
  @spec generation_applied(GenerationObserver.ctx()) :: :ok
  def generation_applied(ctx) do
    Enum.each(all(), fn observer -> observer.generation_applied(ctx) end)
  end
end

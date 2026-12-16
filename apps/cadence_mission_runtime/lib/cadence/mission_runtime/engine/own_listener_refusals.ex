defmodule Cadence.MissionRuntime.Engine.OwnListenerRefusals do
  @moduledoc false

  alias Cadence.MissionRuntime.Engine.Cluster

  # Track only adapters that refused a second connection. Membership dies with the adapter,
  # and uses the existing cluster scope when execution is distributed.
  def track(namespace, mission, contact, path, binding) do
    case Cluster.config(namespace) do
      nil ->
        Registry.register(namespace.registry, {__MODULE__, mission, contact, path, binding}, nil)

      config ->
        :pg.join(Keyword.fetch!(config, :scope), group(namespace, config, mission), self())
    end
  end

  def adapters(namespace, mission) do
    case Cluster.config(namespace) do
      nil ->
        Registry.select(namespace.registry, [
          {{{__MODULE__, mission, :_, :_, :_}, :"$1", :_}, [], [:"$1"]}
        ])

      config ->
        :pg.get_members(Keyword.fetch!(config, :scope), group(namespace, config, mission))
    end
  end

  defp group(namespace, config, mission),
    do: {__MODULE__, Keyword.fetch!(config, :id), namespace.registry, mission}
end

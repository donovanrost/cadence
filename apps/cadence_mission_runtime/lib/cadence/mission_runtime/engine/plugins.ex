defmodule Cadence.MissionRuntime.Engine.Plugins do
  @moduledoc """
  The configured runtime plug-ins (`config :cadence_mission_runtime, :runtime_plugins`, a list of modules
  implementing `Cadence.MissionRuntime.Engine.Contracts.Plugin`) and what they contribute.

  The engine reads this instead of naming a family or a sink of another area. The list is
  validated on every read: a module that is not loaded, or two plug-ins providing one family key,
  raise.
  """

  alias Cadence.MissionRuntime.Engine.Contracts.Plugin

  @doc "The configured plug-in modules, in their configured order."
  @spec all() :: [module()]
  def all do
    plugins = Application.get_env(:cadence_mission_runtime, :runtime_plugins, [])

    Enum.each(plugins, fn plugin ->
      unless Code.ensure_loaded?(plugin) do
        raise ArgumentError, "runtime plug-in #{inspect(plugin)} is not a loaded module"
      end
    end)

    plugins
  end

  @doc "The capability families of every plug-in, merged."
  @spec families() :: %{optional(atom()) => module()}
  def families do
    Enum.reduce(all(), %{}, fn plugin, acc ->
      Map.merge(acc, provided_families(plugin), fn key, first, second ->
        raise ArgumentError,
              "capability family #{inspect(key)} is provided twice: " <>
                "#{inspect(first)} and #{inspect(second)}"
      end)
    end)
  end

  @doc """
  Every plug-in's composed policy, in plug-in order: `compose/2` of each (an empty map for one
  that has none).
  """
  @spec compose_all(keyword(), map()) :: [{module(), map()}]
  def compose_all(opts, shared) when is_list(opts) and is_map(shared) do
    Enum.map(all(), fn plugin ->
      if function_exported?(plugin, :compose, 2),
        do: {plugin, plugin.compose(opts, shared)},
        else: {plugin, %{}}
    end)
  end

  @doc "The output sink modules of every plug-in, in plug-in order."
  @spec sinks() :: [module()]
  def sinks, do: Enum.flat_map(all(), &optional(&1, :output_sinks, []))

  @doc "The children the plug-ins contribute to one group, in plug-in order."
  @spec children(Plugin.group(), [{module(), map()}]) :: [term()]
  def children(group, plugins) when is_list(plugins) do
    plugins
    |> Enum.flat_map(fn {plugin, policy} ->
      if function_exported?(plugin, :children, 2), do: plugin.children(group, policy), else: []
    end)
    |> Enum.reject(&is_nil/1)
  end

  @doc """
  The composition options the plug-ins capture from their own application configuration, in
  plug-in order (a later plug-in's key replaces an earlier one's).
  """
  @spec application_options() :: keyword()
  def application_options do
    Enum.reduce(all(), [], fn plugin, acc ->
      Keyword.merge(acc, optional(plugin, :application_options, []))
    end)
  end

  @doc """
  How long observations are kept, from the first plug-in whose observation store has a say
  (`nil` when none does).
  """
  @spec observation_days() :: pos_integer() | nil
  def observation_days do
    Enum.find_value(all(), &optional(&1, :observation_days, nil))
  end

  @doc "The retention rules of every plug-in, in plug-in order."
  @spec retention_rules() :: [module()]
  def retention_rules, do: Enum.flat_map(all(), &optional(&1, :retention_rules, []))

  defp optional(plugin, function, default) do
    if function_exported?(plugin, function, 0), do: apply(plugin, function, []), else: default
  end

  defp provided_families(plugin) do
    if function_exported?(plugin, :families, 0), do: plugin.families(), else: %{}
  end
end

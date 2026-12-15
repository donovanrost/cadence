defmodule Cadence.Data.Runtime.Plugins do
  @moduledoc """
  The configured runtime plug-ins (`config :cadence_data, :runtime_plugins`, a list of modules
  implementing `Cadence.Data.Runtime.Contracts.Plugin`) and what they contribute.

  The engine reads this instead of naming a family or a sink of another area. The list is
  validated on every read: a module that is not loaded, or two plug-ins providing one family key,
  raise.
  """

  @doc "The configured plug-in modules, in their configured order."
  @spec all() :: [module()]
  def all do
    plugins = Application.get_env(:cadence_data, :runtime_plugins, [])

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

  defp provided_families(plugin) do
    if function_exported?(plugin, :families, 0), do: plugin.families(), else: %{}
  end
end

defmodule Cadence.Platform.Architecture.ContractsEnvironment do
  @moduledoc """
  The environment half of Contracts purity (DEC-ORCH-26): finds calls in a source text that read
  or change application or system environment. A `Contracts` module is a value the layers
  exchange; a configured value reaches it from the owning feature's top module as an argument.

  The scan reads the syntax tree, so a call named in a `@moduledoc`, a string or a comment is not
  a call. Clock and id calls (`DateTime.utc_now/0`, `System.system_time/1`,
  `System.unique_integer/1`) are not environment.
  """

  @application ~w(get_env fetch_env fetch_env! get_all_env compile_env compile_env! put_env delete_env)a
  @system ~w(get_env fetch_env fetch_env! put_env delete_env)a

  @doc "The `Application.*` and `System.*` environment calls in `source`, as strings, sorted."
  @spec calls(String.t()) :: [String.t()]
  def calls(source) do
    case Code.string_to_quoted(source) do
      {:ok, ast} ->
        {_ast, found} =
          Macro.prewalk(ast, MapSet.new(), fn
            {{:., _, [{:__aliases__, _, [module]}, function]}, _, args} = node, acc
            when is_list(args) ->
              {node, add(acc, module, function)}

            node, acc ->
              {node, acc}
          end)

        found |> MapSet.to_list() |> Enum.sort()

      {:error, _} ->
        []
    end
  end

  defp add(acc, :Application, function) when function in @application,
    do: MapSet.put(acc, "Application.#{function}")

  defp add(acc, :System, function) when function in @system,
    do: MapSet.put(acc, "System.#{function}")

  defp add(acc, _module, _function), do: acc
end

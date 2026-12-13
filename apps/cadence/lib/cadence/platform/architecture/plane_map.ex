defmodule Cadence.Platform.Architecture.PlaneMap do
  @moduledoc """
  Reads `planes/MAP.tsv`, the temporary fallback that gives a not-yet-moved module its
  target layer. Rows are keyed by module name, which the move tool rewrites with every
  other text file, so a moved module keeps its row. Z1 deletes this module and the file.

  `dashboards:<layer>` rows take `<layer>`, `library` rows are `:library`.
  """

  @path "planes/MAP.tsv"

  @spec load(Path.t()) :: %{String.t() => %{layer: atom(), node: String.t()}}
  def load(root) do
    case File.read(Path.join(root, @path)) do
      {:ok, text} -> parse(text)
      {:error, _} -> %{}
    end
  end

  @spec parse(String.t()) :: %{String.t() => %{layer: atom(), node: String.t()}}
  def parse(text) do
    text
    |> String.split("\n", trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Enum.reduce(%{}, &add_row/2)
  end

  defp add_row(line, rows) do
    case String.split(line, "\t") do
      [_path, module, _class, target, node] when module != "" ->
        if Map.has_key?(rows, module),
          do: raise(ArgumentError, "planes/MAP.tsv lists #{module} twice"),
          else: Map.put(rows, module, %{layer: layer(target), node: node})

      _ ->
        rows
    end
  end

  defp layer("dashboards:" <> layer), do: layer(layer)

  defp layer(layer) when layer in ~w(management control data platform reads library composition),
    do: String.to_existing_atom(layer)

  defp layer(other), do: raise(ArgumentError, "planes/MAP.tsv has no layer for #{inspect(other)}")
end

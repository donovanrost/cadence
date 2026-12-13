defmodule Cadence.Platform.Architecture.SealedFeatures do
  @moduledoc """
  The features whose public surface (ADR-025 section 4) is enforced, from
  `planes/sealed_features.txt`: one `Layer.Feature` per line (for example
  `Control.Commanding`), `#` comments allowed. A node that leaves a feature in its final shape
  seals it. Z1 replaces the list with "every feature". Deleted by Z1.
  """

  @path "planes/sealed_features.txt"

  @spec load(Path.t()) :: MapSet.t(String.t())
  def load(root) do
    case File.read(Path.join(root, @path)) do
      {:ok, text} ->
        text
        |> String.split("\n", trim: true)
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == "" or String.starts_with?(&1, "#")))
        |> MapSet.new()

      {:error, _} ->
        MapSet.new()
    end
  end
end

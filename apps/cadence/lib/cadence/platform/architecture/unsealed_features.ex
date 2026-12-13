defmodule Cadence.Platform.Architecture.UnsealedFeatures do
  @moduledoc """
  The features not yet held to ADR-025 section 4, from `planes/unsealed_features.txt`: one
  `Layer.Feature` per line (for example `Control.Commanding`), `#` comments allowed.

  Every plane and Platform feature is sealed unless it is listed. A seal node deletes its
  features' lines; a listed feature with no surface edge fails the check, so a line cannot
  outlive the work that made it unnecessary. Z1z deletes the file and this module.
  """

  @path "planes/unsealed_features.txt"

  @spec path() :: String.t()
  def path, do: @path

  @spec load(Path.t()) :: MapSet.t(String.t())
  def load(root) do
    case File.read(Path.join(root, @path)) do
      {:ok, text} -> parse(text)
      {:error, _} -> MapSet.new()
    end
  end

  @spec parse(String.t()) :: MapSet.t(String.t())
  def parse(text) do
    text
    |> String.split("\n", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == "" or String.starts_with?(&1, "#")))
    |> MapSet.new()
  end
end

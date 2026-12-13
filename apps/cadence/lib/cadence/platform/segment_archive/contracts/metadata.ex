defmodule Cadence.Platform.SegmentArchive.Contracts.Metadata do
  @moduledoc "Metadata matching for replay scopes over archived entries."

  @doc "Whether `metadata` holds every `match` pair (string or original key)."
  @spec match?(map() | nil, map() | nil) :: boolean()
  def match?(_metadata, nil), do: true

  def match?(metadata, match) when is_map(match) do
    metadata = metadata || %{}

    Enum.all?(match, fn {key, value} ->
      Map.get(metadata, to_string(key)) == value or Map.get(metadata, key) == value
    end)
  end
end

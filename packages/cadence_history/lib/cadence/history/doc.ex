defmodule Cadence.History.Doc do
  @moduledoc """
  The product's JSON document shape (`Cadence.Platform.JsonDocument`): a value wrapped as
  `{"value": ...}` with atoms as strings and instants as ISO 8601. Re-stated here because the package
  has no dependency on the product; `test/doc_test.exs` pins the cases the recipe uses.
  """

  @doc "Encodes a term the way the product stores it inside a document."
  @spec encode(term()) :: term()
  def encode(%NaiveDateTime{} = value), do: NaiveDateTime.to_iso8601(value) <> "Z"

  def encode(value)
      when is_binary(value) or is_number(value) or is_boolean(value) or is_nil(value), do: value

  def encode(value) when is_atom(value), do: Atom.to_string(value)
  def encode(value) when is_list(value), do: Enum.map(value, &encode/1)

  def encode(value) when is_map(value),
    do: Map.new(value, fn {k, v} -> {to_string(k), encode(v)} end)

  @doc "`{\"value\": encoded}`."
  @spec wrap(term()) :: map()
  def wrap(value), do: %{"value" => encode(value)}
end

defmodule Cadence.Platform.Params do
  @moduledoc """
  Small helpers for reading optional values out of request params, attrs and options.

  Each function names one behaviour; none trims. The call sites that used to carry a private copy
  of these now import them, so a copy that behaves differently keeps its own name instead of
  shadowing one of these.

  | function              | `nil` | `""`  | non-empty text | anything else |
  |-----------------------|-------|-------|----------------|---------------|
  | `blank_to_nil/1`      | `nil` | `nil` | itself         | `nil`         |
  | `empty_string_to_nil/1` | `nil` | `nil` | itself         | itself        |
  | `optional_string!/2`  | `nil` | raise | itself         | raise         |
  """

  @doc """
  Non-empty text stays; `nil`, `""` and every non-text value become `nil`. Whitespace is kept, so
  `"  "` stays `"  "`.
  """
  @spec blank_to_nil(term()) :: binary() | nil
  def blank_to_nil(value) when is_binary(value) and value != "", do: value
  def blank_to_nil(_value), do: nil

  @doc """
  `""` becomes `nil`; every other value, including non-text, passes through unchanged.
  """
  @spec empty_string_to_nil(value) :: value | nil when value: term()
  def empty_string_to_nil(""), do: nil
  def empty_string_to_nil(value), do: value

  @doc """
  An optional non-empty string: `nil` stays `nil`, non-empty text stays, anything else (including
  `""`) raises `ArgumentError` with `message`.
  """
  @spec optional_string!(term(), String.t()) :: binary() | nil
  def optional_string!(nil, _message), do: nil
  def optional_string!(value, _message) when is_binary(value) and value != "", do: value
  def optional_string!(_value, message), do: raise(ArgumentError, message)

  @doc """
  Puts `key` in `map` unless `value` is `nil`. `false`, `""`, `[]` and `%{}` are put.
  """
  @spec maybe_put(map(), term(), term()) :: map()
  def maybe_put(map, _key, nil), do: map
  def maybe_put(map, key, value), do: Map.put(map, key, value)
end

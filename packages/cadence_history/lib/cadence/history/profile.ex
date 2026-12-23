defmodule Cadence.History.Profile do
  @moduledoc """
  The recipe's rates and mixes, read from `dev/aged/profile.json`.

  The file is the single source: the aged build, the scaling fixtures and the invariants read the same
  numbers. `digest/1` is part of a snapshot's key, so a changed rate means a rebuild.
  """

  @enforce_keys [:raw, :seed, :days]
  defstruct [:raw, :seed, :days]

  @type t :: %__MODULE__{raw: map(), seed: integer(), days: pos_integer()}

  @doc "Reads and decodes a profile file."
  @spec load!(Path.t()) :: t()
  def load!(path), do: path |> File.read!() |> from_json!()

  @doc "Decodes a profile document."
  @spec from_json!(binary()) :: t()
  def from_json!(json) do
    raw = Jason.decode!(json)
    %__MODULE__{raw: raw, seed: raw["seed"], days: raw["days"]}
  end

  @doc "The same profile with another history length (the scaling quantity `days`)."
  @spec with_days(t(), pos_integer()) :: t()
  def with_days(%__MODULE__{} = profile, days), do: %{profile | days: days}

  @doc "A value at a path of keys in the profile document."
  @spec get(t(), [binary()]) :: term()
  def get(%__MODULE__{raw: raw}, path), do: get_in(raw, path)

  @doc "A content digest of the document (not of the file bytes) and the day count."
  @spec digest(t()) :: binary()
  def digest(%__MODULE__{raw: raw, days: days}) do
    :crypto.hash(:sha256, :erlang.term_to_binary({raw, days}, [:deterministic]))
    |> Base.encode16(case: :lower)
    |> binary_part(0, 12)
  end
end

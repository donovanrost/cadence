defmodule Cadence.Platform.Attention.Contracts.Resolution do
  @moduledoc """
  An issue that closed lately (the console fades its row out). `fields` holds the source's own
  keys; `resolved_by` is a source-supplied actor map or a bare kind.
  """

  @enforce_keys [:source, :key]
  defstruct source: nil,
            key: nil,
            resolved_by: nil,
            action: nil,
            resolved_at: nil,
            note: nil,
            fields: %{}

  @type t :: %__MODULE__{
          source: String.t(),
          key: String.t(),
          resolved_by: map() | String.t() | nil,
          action: String.t() | nil,
          resolved_at: DateTime.t() | nil,
          note: String.t() | nil,
          fields: map()
        }

  @doc "A resolution from a source's row: `id` is the key, the other named keys are the struct's."
  @spec from_row(map()) :: t()
  def from_row(%{source: source, id: key} = row) do
    %__MODULE__{
      source: source,
      key: key,
      resolved_by: Map.get(row, :resolved_by),
      action: Map.get(row, :action),
      resolved_at: Map.get(row, :resolved_at),
      note: Map.get(row, :note),
      fields: Map.drop(row, [:source, :id, :resolved_by, :action, :resolved_at, :note])
    }
  end
end

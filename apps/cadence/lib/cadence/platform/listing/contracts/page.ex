defmodule Cadence.Platform.Listing.Contracts.Page do
  @moduledoc "One page of a filtered list plus the filter's total count."

  @enforce_keys [:items, :total_count, :page, :page_size]
  defstruct [:items, :total_count, :page, :page_size]

  @type t :: %__MODULE__{
          items: list(),
          total_count: non_neg_integer(),
          page: pos_integer(),
          page_size: pos_integer()
        }
end

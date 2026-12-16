defmodule Cadence.Telemetry.Query.Contracts.SampleQuery do
  @moduledoc """
  An exact physical sample lookup.

  Wraps the already authorized `Cadence.Telemetry.Storage.Contracts.PhysicalSampleQuery`.
  The caller has authorized the request and resolved the source binding; the
  lookup never falls back to latest, canonical or history reads.
  """

  alias Cadence.Telemetry.Storage.Contracts.PhysicalSampleQuery

  @enforce_keys [:query]
  defstruct [:query]

  @type t :: %__MODULE__{query: PhysicalSampleQuery.t()}

  @spec new(PhysicalSampleQuery.t()) :: t()
  def new(%PhysicalSampleQuery{} = query), do: %__MODULE__{query: query}
end

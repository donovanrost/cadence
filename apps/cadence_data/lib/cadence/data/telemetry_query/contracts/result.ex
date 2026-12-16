defmodule Cadence.Data.TelemetryQuery.Contracts.Result do
  @moduledoc """
  What a query read, per point, in the order of `Query.point_ids`.

  Each point carries the store's own `Cadence.MissionRuntime.Engine.Contracts.Sample` structs
  (not copies) or envelope buckets, and the store's diagnostics. For `:latest`
  and `:history` the result also carries the observation identity states of
  every identity found on the samples, read in one batch, and each point's
  `identity_ids`; Reads turns them into the revision summary. For `:watermark`
  each point carries its normalized watermark and the result carries the
  aggregate over the points.

  `notes` is reserved for structured findings; Data never produces a dashboard
  warning.
  """

  alias Cadence.MissionRuntime.Engine.Contracts.Sample

  @type point :: %{
          required(:point_id) => binary(),
          required(:samples) => [Sample.t()],
          required(:buckets) => [map()],
          required(:diagnostics) => map(),
          required(:identity_ids) => [binary()],
          required(:watermark) => map() | nil
        }

  @type watermark :: %{
          required(:confidence) => :best_effort | :unknown,
          required(:complete_through) => DateTime.t() | nil,
          required(:latest_receipt_time) => DateTime.t() | nil,
          required(:retention_starts_at) => DateTime.t() | nil
        }

  @type failure :: %{point_id: binary() | nil, reason: term()}

  @enforce_keys [:kind]
  defstruct kind: nil,
            points: [],
            identity_states: %{},
            watermark: nil,
            notes: []

  @type t :: %__MODULE__{
          kind: :latest | :history | :decimated | :watermark,
          points: [point()],
          identity_states: %{optional(binary()) => struct()},
          watermark: watermark() | nil,
          notes: [term()]
        }
end

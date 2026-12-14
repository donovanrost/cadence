defmodule Cadence.Data.TelemetryQuery.Contracts.Query do
  @moduledoc """
  What to read from a telemetry series store, already resolved by the caller.

  The caller (Reads, for the dashboard engine) owns every decision that needs
  dashboard meaning: which clock, which window, which sampling mode, which
  scope. It hands Data plain values. Data turns them into store options and
  runs one store call per point.

  `kind` selects the read:

    * `:latest`: the newest sample of each point. With `replay_run_id` or a `to`
      bound it is the newest receipt-time sample at or before `to`, read from
      history; otherwise it is the current value.
    * `:history`: bounded raw samples per point, on `time_axis`.
    * `:decimated`: native min/max envelope buckets per point, on `time_axis`.
    * `:watermark`: the receipt-time watermark per point between `from` and `to`.

  `from` and `to` are the bounds on `time_axis` (`:receipt_time` or
  `:generation_time`); `:latest` and `:watermark` read receipt time only.
  `selection_view` and `validity_state` are the selection policy inputs
  (`Cadence.Data.Telemetry.Contracts.SelectionPolicy`).
  """

  @kinds [:latest, :history, :decimated, :watermark]

  @enforce_keys [:kind, :organization_id, :mission_id, :point_ids]
  defstruct kind: nil,
            organization_id: nil,
            mission_id: nil,
            point_ids: [],
            realm: nil,
            replay_run_id: nil,
            spacecraft_id: nil,
            source_endpoint_ids: [],
            time_axis: nil,
            from: nil,
            to: nil,
            limit: nil,
            order: nil,
            target_points: nil,
            bucket_width_ms: nil,
            selection_view: nil,
            validity_state: nil

  @type kind :: :latest | :history | :decimated | :watermark
  @type time_axis :: :receipt_time | :generation_time

  @type t :: %__MODULE__{
          kind: kind(),
          organization_id: binary(),
          mission_id: binary(),
          point_ids: [binary()],
          realm: atom() | binary() | nil,
          replay_run_id: binary() | nil,
          spacecraft_id: binary() | nil,
          source_endpoint_ids: [binary()],
          time_axis: time_axis() | nil,
          from: DateTime.t() | nil,
          to: DateTime.t() | nil,
          limit: pos_integer() | nil,
          order: :asc | :desc | nil,
          target_points: pos_integer() | nil,
          bucket_width_ms: pos_integer() | nil,
          selection_view: atom() | binary() | nil,
          validity_state: atom() | binary() | nil
        }

  @doc "The query kinds."
  @spec kinds() :: [kind()]
  def kinds, do: @kinds
end

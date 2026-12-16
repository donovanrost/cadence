defmodule Cadence.Contribution.Dashboards.Frame do
  @moduledoc """
  Normalized dashboard data frame.

  Sources differ; widgets consume Frames.
  """

  alias Cadence.Boundary.ContractNormalization
  alias Cadence.Contribution.Dashboards.Field

  @type source :: atom()
  @type shape :: :scalar | :wide | :long | :events | :intervals | :matrix

  @type t :: %__MODULE__{
          frame_id: binary() | nil,
          source: source(),
          shape: shape(),
          time_axis: :generation_time | :receipt_time | :occurred_at | nil,
          scope: map(),
          fields: [Field.t()],
          overlays: map(),
          meta: map()
        }

  defstruct [
    :frame_id,
    :source,
    :shape,
    :time_axis,
    scope: %{},
    fields: [],
    overlays: %{},
    meta: %{}
  ]

  @shapes [:scalar, :wide, :long, :events, :intervals, :matrix]
  @time_axes [:generation_time, :receipt_time, :occurred_at]

  @spec shapes() :: [shape()]
  def shapes, do: @shapes

  @spec time_axes() :: [:generation_time | :receipt_time | :occurred_at]
  def time_axes, do: @time_axes

  @doc "`logical_sources` are the logical sources the deployment knows; any other source normalizes to `nil`."
  @spec new(map() | t(), [atom()]) :: t()
  def new(attrs, logical_sources), do: normalize(attrs, logical_sources)

  @spec normalize(map() | t(), [atom()]) :: t() | nil
  def normalize(frame, logical_sources)

  def normalize(%__MODULE__{} = frame, logical_sources) do
    %__MODULE__{
      frame
      | source: ContractNormalization.known_atom(frame.source, logical_sources),
        shape: ContractNormalization.known_atom(frame.shape, @shapes),
        time_axis: ContractNormalization.known_atom(frame.time_axis, @time_axes),
        scope: ContractNormalization.map_or_default(frame.scope),
        fields: normalize_fields(frame.fields),
        overlays: ContractNormalization.map_or_default(frame.overlays),
        meta: ContractNormalization.map_or_default(frame.meta)
    }
  end

  def normalize(frame, logical_sources) when is_map(frame) do
    %__MODULE__{
      frame_id: ContractNormalization.attr(frame, :frame_id),
      source:
        frame
        |> ContractNormalization.attr(:source)
        |> ContractNormalization.known_atom(logical_sources),
      shape:
        frame
        |> ContractNormalization.attr(:shape)
        |> ContractNormalization.known_atom(@shapes),
      time_axis:
        frame
        |> ContractNormalization.attr(:time_axis)
        |> ContractNormalization.known_atom(@time_axes),
      scope:
        frame
        |> ContractNormalization.attr(:scope, %{})
        |> ContractNormalization.map_or_default(),
      fields:
        frame
        |> ContractNormalization.attr(:fields, [])
        |> normalize_fields(),
      overlays:
        frame
        |> ContractNormalization.attr(:overlays, %{})
        |> ContractNormalization.map_or_default(),
      meta:
        frame
        |> ContractNormalization.attr(:meta, %{})
        |> ContractNormalization.map_or_default()
    }
  end

  def normalize(_other, _logical_sources), do: nil

  defp normalize_fields(fields) when is_list(fields),
    do: Enum.map(fields, &(Field.normalize(&1) || &1))

  defp normalize_fields(fields), do: fields
end

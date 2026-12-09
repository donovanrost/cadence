defmodule Cadence.Reads.PointHistory.States do
  @moduledoc """
  A boolean or text point over time as **value changes** (#696): not buckets of min/max/mean (there
  is no mean of `true` and "SAFE"), but a row each time the value differs from the one before, with
  when it changed to it, how long (to the last sample of that run), and how many samples it held.
  A boolean draws as a two-state step from these; a text point lists them.

  One craft only: interleaving two spacecraft's values has no meaning, so the caller asks for one
  (`spacecraft_id`). The window is read raw, bounded (`@raw_sample_limit`) on the chosen clock
  (`:generation_time` or `:receipt_time`) and collapsed here; `truncated` says the cap cut the read
  or that older changes were dropped to fit `max_points`. **When the cap cuts, it keeps the newest
  samples** (the read is newest-first with the limit, then put back in order): the current state is
  what a status step must show, so the window's oldest end is what goes.
  """

  alias Cadence.Reads.PointHistory.Window
  alias Cadence.Telemetry.Sample

  @raw_sample_limit 20_000

  @type change :: %{
          t: DateTime.t(),
          t_end: DateTime.t(),
          value: boolean() | binary(),
          samples: pos_integer()
        }

  @spec load(binary(), binary(), binary(), map()) :: {:ok, map()}
  def load(organization_id, mission_id, point_id, %{kind: kind} = q) do
    axis = q[:time_axis] || :generation_time
    cap = q[:raw_sample_limit] || @raw_sample_limit

    # The cap keeps the newest samples; the changes are collapsed oldest first.
    {samples, capped?} = Window.capped(organization_id, mission_id, point_id, q, axis, cap)
    changes = changes(samples, kind, axis)
    max_changes = q[:max_points] || 500
    dropped? = length(changes) > max_changes

    {:ok,
     %{
       kind: kind,
       changes: Enum.take(changes, -max_changes),
       samples: length(samples),
       truncated: capped? or dropped?,
       bucket_width_ms: nil,
       buckets: []
     }}
  end

  @doc """
  The changes of ordered samples (oldest first): consecutive samples with the same value are one run.
  Samples with no usable value are skipped, never read as a change.
  """
  @spec changes([Sample.t()], :boolean | :text, :generation_time | :receipt_time) :: [change()]
  def changes(samples, kind, axis) do
    samples
    |> Enum.flat_map(fn %Sample{} = sample ->
      case {value(sample, kind), time(sample, axis)} do
        {{:ok, value}, %DateTime{} = at} -> [{at, value}]
        _unusable -> []
      end
    end)
    |> Enum.reduce([], &run/2)
    |> Enum.reverse()
  end

  defp run({at, value}, [%{value: value} = current | rest]),
    do: [%{current | t_end: at, samples: current.samples + 1} | rest]

  defp run({at, value}, acc), do: [%{t: at, t_end: at, value: value, samples: 1} | acc]

  defp time(%Sample{} = sample, :receipt_time), do: sample.receipt_time
  defp time(%Sample{} = sample, _generation), do: sample.generation_time || sample.receipt_time

  defp value(%Sample{} = sample, kind) do
    raw =
      if is_nil(sample.engineering_value), do: sample.raw_value, else: sample.engineering_value

    normalize(raw, kind)
  end

  defp normalize(value, :boolean) when is_boolean(value), do: {:ok, value}
  defp normalize(value, :boolean) when value in [0, 1], do: {:ok, value == 1}
  defp normalize(value, :boolean) when value in [0.0, 1.0], do: {:ok, value == 1.0}
  defp normalize(value, :boolean) when value in ["true", "false"], do: {:ok, value == "true"}
  defp normalize(value, :text) when is_binary(value), do: {:ok, printable(value)}
  defp normalize(nil, _kind), do: :error
  defp normalize(_other, _kind), do: :error

  # Text the wire can carry: valid UTF-8 as is, anything else as hex (never a cut-off string).
  defp printable(value) do
    if String.valid?(value), do: value, else: "0x" <> Base.encode16(value, case: :lower)
  end
end

defmodule CadenceWeb.Console.Telemetry.PointJSON do
  @moduledoc "Wire shapes for point history and limit intervals. Contract: docs/apogee/api/ops.md."

  alias Cadence.Telemetry.Limits.Contracts.DefinitionInterval
  alias CadenceWeb.Console.WireValue

  @thresholds [
    {"red_low", :red_low},
    {"yellow_low", :yellow_low},
    {"yellow_high", :yellow_high},
    {"red_high", :red_high}
  ]

  # A boolean or text point's value changes (#696); `nil` for a point shown as buckets.
  defp changes(%{changes: changes}) do
    Enum.map(changes, fn change ->
      %{t: change.t, t_end: change.t_end, value: change.value, samples: change.samples}
    end)
  end

  defp changes(_history), do: nil

  @spec history(binary(), map(), map(), map()) :: map()
  def history(point_id, window, history, info) do
    %{
      point_id: point_id,
      unit: info.unit,
      description: info.description,
      spacecraft_id: window.spacecraft_id,
      from: window.from,
      to: window.to,
      kind: Atom.to_string(info.kind),
      bucket_width_ms: history.bucket_width_ms,
      truncated: history.truncated,
      resolution: Atom.to_string(history.resolution),
      changes: changes(history),
      time_axis: if(window.time_axis == :receipt_time, do: "receipt", else: "generation"),
      buckets: buckets(history.buckets)
    }
  end

  @doc """
  The same window for several spacecraft (the sister sparks): one series per spacecraft, each with
  its own `resolution`.
  """
  @spec histories(binary(), map(), map()) :: map()
  def histories(point_id, window, %{bucket_width_ms: width_ms, series: series}) do
    %{
      point_id: point_id,
      from: window.from,
      to: window.to,
      bucket_width_ms: width_ms,
      series:
        Enum.map(series, fn entry ->
          %{
            spacecraft_id: entry.spacecraft_id,
            resolution: Atom.to_string(entry.resolution),
            buckets: buckets(entry.buckets)
          }
        end)
    }
  end

  defp buckets(buckets) do
    Enum.map(buckets, fn bucket ->
      %{
        t: bucket.t,
        t_end: bucket.t_end,
        min: WireValue.encode(bucket.min),
        max: WireValue.encode(bucket.max),
        last: WireValue.encode(bucket.last),
        mean: WireValue.encode(bucket.mean),
        count: bucket.count
      }
    end)
  end

  @spec limit_intervals(binary(), map(), %{
          intervals: [DefinitionInterval.t()],
          reasons: [atom()],
          truncated?: boolean()
        }) :: map()
  def limit_intervals(point_id, window, %{
        intervals: intervals,
        reasons: reasons,
        truncated?: truncated
      }) do
    %{
      point_id: point_id,
      spacecraft_id: window.spacecraft_id,
      from: window.from,
      to: window.to,
      intervals: Enum.map(intervals, &interval/1),
      reasons: Enum.map(reasons, &Atom.to_string/1),
      truncated: truncated
    }
  end

  defp interval(%DefinitionInterval{} = interval) do
    thresholds = interval.thresholds || %{}

    %{
      from: interval.active_from,
      to: interval.active_to,
      limit_set_name: interval.limit_set_name,
      limit_definition_id: interval.limit_definition_id,
      limit_definition_version: interval.limit_definition_version,
      kind: kind(interval),
      revision_id: interval.metadata["revision_id"],
      policy_id: interval.metadata["policy_id"],
      rule_ids: interval.metadata["rule_ids"],
      unrepresented: interval.metadata["unrepresented"],
      contexts: interval.metadata["contexts"],
      conditional: interval.metadata["conditional"],
      scope: %{
        type: interval.scope_type && to_string(interval.scope_type),
        ref: interval.scope_ref
      },
      thresholds:
        Map.new(@thresholds, fn {key, atom} ->
          {key, WireValue.encode(Map.get(thresholds, key, Map.get(thresholds, atom)))}
        end)
    }
  end

  defp kind(%DefinitionInterval{event_type: :monitoring_rule}), do: "monitoring_rule"
  defp kind(%DefinitionInterval{}), do: "limit_definition"
end

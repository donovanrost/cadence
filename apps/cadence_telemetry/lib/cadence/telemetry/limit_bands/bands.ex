defmodule Cadence.Telemetry.LimitBands.Bands do
  @moduledoc """
  The threshold bands a list of monitoring rules draws (pure, #1127).

  A band chart has four lines, `red_low`, `yellow_low`, `yellow_high`, `red_high`. A rule draws one
  when it is a `comparison` with `<`, `<=` (a low line at its value) or `>`, `>=` (a high line), or a
  `range` that alarms *outside* its bounds (`lower` is the low line, `upper` the high). Its severity
  picks the colour through `AlarmLevel` (`:caution` is yellow, `:critical` is red). Where several
  rules claim a line the one nearest normal wins (the highest low, the lowest high), the one the
  evaluator would trip first.

  Every other rule (`==`, `!=`, an alarm *inside* a range, enumerated, boolean, string, a bound that
  isn't a number, a severity that raises no alarm) can't be drawn as a line: it is counted in
  `unrepresented`, never dropped without trace.
  """

  alias Cadence.Telemetry.Semantics.Contracts.AlarmLevel

  @type t :: %{
          thresholds: %{optional(binary()) => number()},
          rule_ids: [binary()],
          unrepresented: non_neg_integer()
        }

  @spec of_rules([map()]) :: t()
  def of_rules(rules) when is_list(rules) do
    drawn = Enum.map(rules, &lines/1)

    thresholds =
      drawn
      |> Enum.flat_map(fn
        {:ok, lines, _id} -> lines
        :unrepresented -> []
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {line, values} -> {line, nearest_to_normal(line, values)} end)

    %{
      thresholds: thresholds,
      rule_ids: for({:ok, [_ | _], id} <- drawn, is_binary(id), do: id) |> Enum.sort(),
      unrepresented: Enum.count(drawn, &(&1 == :unrepresented))
    }
  end

  defp nearest_to_normal(line, values) do
    if String.ends_with?(line, "_low"), do: Enum.max(values), else: Enum.min(values)
  end

  # `{:ok, [{line, value}], rule_id}` or `:unrepresented`.
  defp lines(rule) do
    with {:ok, colour} <- colour(get(rule, :severity)),
         {:ok, lines} <- kind_lines(kind(get(rule, :kind)), rule, colour) do
      {:ok, lines, get(rule, :rule_id)}
    else
      _undrawable -> :unrepresented
    end
  end

  defp kind_lines(:comparison, rule, colour) do
    value = get(rule, :value)

    cond do
      not is_number(value) -> :error
      operator(get(rule, :operator)) in [:<, :<=] -> {:ok, [{colour <> "_low", value}]}
      operator(get(rule, :operator)) in [:>, :>=] -> {:ok, [{colour <> "_high", value}]}
      true -> :error
    end
  end

  defp kind_lines(:range, rule, colour) do
    lower = get(rule, :lower)
    upper = get(rule, :upper)

    lines =
      for {line, bound} <- [{colour <> "_low", lower}, {colour <> "_high", upper}],
          is_number(bound),
          do: {line, bound}

    if get(rule, :outside) == true and lines != [], do: {:ok, lines}, else: :error
  end

  defp kind_lines(_other, _rule, _colour), do: :error

  defp colour(severity) do
    case AlarmLevel.level(severity) do
      :caution -> {:ok, "yellow"}
      :critical -> {:ok, "red"}
      _no_alarm -> :error
    end
  end

  defp kind(kind) when kind in [nil, :comparison, "comparison"], do: :comparison
  defp kind(kind) when kind in [:range, "range"], do: :range
  defp kind(_other), do: :other

  defp operator(operator) when operator in [:<, :<=, :>, :>=], do: operator
  defp operator("<"), do: :<
  defp operator("<="), do: :<=
  defp operator(">"), do: :>
  defp operator(">="), do: :>=
  defp operator(_other), do: nil

  defp get(rule, key), do: Map.get(rule, key, Map.get(rule, Atom.to_string(key)))
end

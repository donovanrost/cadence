defmodule Cadence.Telemetry.LimitBands.BandsTest do
  use ExUnit.Case, async: true

  alias Cadence.Telemetry.LimitBands.Bands

  defp rule(attrs), do: Map.merge(%{kind: :comparison, severity: :warning}, attrs)

  test "a comparison draws a high or a low line, by severity" do
    rules = [
      rule(%{operator: :>, value: 5, severity: :warning, rule_id: "a"}),
      rule(%{operator: ">=", value: 20, severity: :critical, rule_id: "b"}),
      rule(%{operator: :<, value: 1, severity: :critical, rule_id: "c"}),
      rule(%{operator: "<=", value: 3, severity: :watch, rule_id: "d"})
    ]

    assert %{
             thresholds: %{
               "yellow_high" => 5,
               "red_high" => 20,
               "red_low" => 1,
               "yellow_low" => 3
             },
             rule_ids: ["a", "b", "c", "d"],
             unrepresented: 0
           } = Bands.of_rules(rules)
  end

  test "a range that alarms outside its bounds draws both lines; one that alarms inside draws none" do
    outside = rule(%{kind: :range, lower: 24.0, upper: 34.0, outside: true, severity: :critical})
    inside = rule(%{kind: :range, lower: 24.0, upper: 34.0, outside: false})

    assert %{thresholds: %{"red_low" => 24.0, "red_high" => 34.0}, unrepresented: 0} =
             Bands.of_rules([outside])

    assert %{thresholds: thresholds, unrepresented: 1} = Bands.of_rules([inside])
    assert thresholds == %{}
  end

  test "of several rules claiming a line, the one nearest normal wins" do
    high = [
      rule(%{operator: :>, value: 30, severity: :critical}),
      rule(%{operator: :>, value: 25, severity: :critical})
    ]

    low = [
      rule(%{operator: :<, value: 2, severity: :critical}),
      rule(%{operator: :<, value: 4, severity: :critical})
    ]

    assert %{thresholds: %{"red_high" => 25}} = Bands.of_rules(high)
    assert %{thresholds: %{"red_low" => 4}} = Bands.of_rules(low)
  end

  test "what a line can't draw is counted, never dropped without trace" do
    rules = [
      rule(%{operator: :==, value: 3}),
      rule(%{operator: :!=, value: 3}),
      rule(%{kind: :enumerated, values: ["SAFE"]}),
      rule(%{kind: :boolean, value: true}),
      rule(%{kind: :string, operator: :==, value: "x"}),
      rule(%{operator: :>, value: "text"}),
      rule(%{operator: :>, value: 9, severity: :normal}),
      rule(%{operator: :>, value: 9, severity: :critical, rule_id: "drawn"})
    ]

    assert %{thresholds: %{"red_high" => 9}, rule_ids: ["drawn"], unrepresented: 7} =
             Bands.of_rules(rules)
  end

  test "string-keyed rules, as a stored plan may carry them, draw the same" do
    rules = [%{"kind" => "comparison", "operator" => ">", "value" => 7, "severity" => "critical"}]
    assert %{thresholds: %{"red_high" => 7}} = Bands.of_rules(rules)
  end
end

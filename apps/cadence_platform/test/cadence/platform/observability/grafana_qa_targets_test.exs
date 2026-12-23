defmodule Cadence.Platform.Observability.GrafanaQaTargetsTest do
  use Cadence.UnitCase, async: true

  # The provisioned QA alert rules and the screen dashboard's target lines must carry the numbers in
  # docs/qa/targets.json (DEC-P1-1), the one source the user approves.
  @root Path.expand("../../../../../..", __DIR__)
  @targets_candidates ["docs/qa/targets.json"]
  @rules_path Path.join(@root, "dev/grafana/provisioning/alerting/cadence-qa-targets.yaml")
  @screens_path Path.join(
                  @root,
                  "dev/grafana/provisioning/dashboards/json/cadence-qa-screens.json"
                )

  # Every target F3 promises to watch: a rule must exist for each, so a removed rule fails too.
  @required_targets [
    "screen.warm_ready_p95_ms.reference.ops",
    "screen.warm_ready_p95_ms.reference.setup",
    "screen.warm_ready_p95_ms.reference.admin",
    "screen.warm_ready_p95_ms.reference.data",
    "screen.cold_ready_p95_ms.ops",
    "screen.cold_ready_p95_ms.setup",
    "screen.cold_ready_p95_ms.admin",
    "screen.cold_ready_p95_ms.data",
    "screen.boot_ms",
    "screen.inp_ms",
    "screen.cls",
    "endpoint.p95_ms.data.reference",
    "endpoint.p95_ms.write.reference",
    "endpoint.p95_ms.channel_join.reference",
    "endpoint.p95_ms.first_snapshot.reference"
  ]

  defp targets do
    path = Enum.find_value(@targets_candidates, &existing(Path.join(@root, &1)))
    path |> File.read!() |> Jason.decode!()
  end

  defp existing(path), do: if(File.exists?(path), do: path)

  defp value_at(targets, dotted), do: get_in(targets, String.split(dotted, "."))

  defp rules do
    @rules_path
    |> YamlElixir.read_from_file!()
    |> Map.fetch!("groups")
    |> Enum.flat_map(& &1["rules"])
  end

  defp threshold(rule) do
    rule["data"]
    |> Enum.find(&(&1["refId"] == "C"))
    |> get_in(["model", "conditions"])
    |> hd()
    |> get_in(["evaluator", "params"])
    |> hd()
  end

  defp in_ms(value, "s"), do: value * 1000
  defp in_ms(value, _unit), do: value

  test "every alert threshold equals the number in docs/qa/targets.json" do
    targets = targets()

    for %{"labels" => %{"target" => path} = labels} = rule <- rules() do
      expected = value_at(targets, path)
      assert is_number(expected), "#{rule["uid"]}: #{path} is not a number in targets.json"

      assert_in_delta in_ms(threshold(rule), labels["target_unit"]),
                      expected * 1.0,
                      1.0e-6,
                      "#{rule["uid"]} drifted from #{path}"
    end
  end

  test "every promised target has a rule" do
    covered = for %{"labels" => %{"target" => path}} <- rules(), into: MapSet.new(), do: path
    assert MapSet.new(@required_targets) |> MapSet.difference(covered) |> MapSet.to_list() == []
  end

  test "rules are local only: no notification settings" do
    document = YamlElixir.read_from_file!(@rules_path)
    refute Map.has_key?(document, "contactPoints")
    refute Map.has_key?(document, "policies")
    assert Enum.all?(rules(), &(not Map.has_key?(&1, "notification_settings")))
  end

  test "the screens dashboard draws each class's warm and cold target line from targets.json" do
    targets = targets()
    dashboard = @screens_path |> File.read!() |> Jason.decode!()
    panels = Enum.flat_map(dashboard["panels"], &[&1 | &1["panels"] || []])

    for {class, warm} <- targets["screen"]["warm_ready_p95_ms"]["reference"] do
      assert target_line(panels, "warm", class) == warm
      assert target_line(panels, "cold", class) == targets["screen"]["cold_ready_p95_ms"][class]
    end
  end

  defp target_line(panels, temperature, class) do
    panel = Enum.find(panels, &(&1["description"] == "target-line: #{temperature} #{class}"))
    assert panel, "no #{temperature} #{class} ready panel"

    panel
    |> get_in(["fieldConfig", "defaults", "thresholds", "steps"])
    |> Enum.find_value(&(&1["color"] == "red" && &1["value"]))
  end
end

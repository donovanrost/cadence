defmodule Cadence.Fleet.ChangeSets.BatchedOverridesTest do
  @moduledoc """
  QA-13001 (R134): a change set's override edits cost the same however many spacecraft they name:
  the spacecraft and their overrides are read once, and the rows are set and reset in one
  statement each. The answers are the ones the edits give one at a time.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  import Cadence.ActivationGovernanceFixtures, only: [with_approval_required: 1]

  alias Cadence.Fleet.Configuration
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.Overrides

  setup do
    on_exit(with_approval_required(false))
    fresh("overrides")
  end

  test "applying override edits costs the same statements for 5 and 50 spacecraft" do
    small = measure(5)
    large = measure(50)
    assert small == large, "5 spacecraft: #{small} statements, 50 spacecraft: #{large}"
  end

  test "setting, changing and resetting overrides in one set writes what each edit says", c do
    [a, b, d] = apply_ops(c, "Three", adds(3, 1))
    apply_ops(c, "Seed", [override(a, "ttc", ["s1"]), override(b, "ttc", ["s2"])])

    apply_ops(c, "Run", [
      override(a, "ttc", ["s9"]),
      %{kind: "spacecraft_override", action: :update, entity_id: b, changes: [edit_value(nil)]},
      override(d, "ttc", ["s3"])
    ])

    held = Overrides.list(c.org, c.mission, [a, b, d])
    assert held[a]["routing.ttc.excluded_stations"].value == ["s9"]
    refute Map.has_key?(held, b)
    assert held[d]["routing.ttc.excluded_stations"].value == ["s3"]
  end

  test "an override a path may not hold is refused at stage, as before", c do
    [a] = apply_ops(c, "One", adds(1, 1))

    bad = %{
      kind: "spacecraft_override",
      action: :update,
      entity_id: a,
      changes: [%{path: "nonsense/path", value: %{"value" => 1, "reason" => "x"}}]
    }

    assert {:error, {:invalid_op, 0, [%{message: message}]}} =
             Configuration.stage(c.scope, c.mission, %{summary: "Bad"}, [bad])

    assert message =~ "can't be overridden"
  end

  defp measure(n) do
    c = fresh("count#{n}")
    ids = apply_ops(c, "Seed #{n}", adds(n, 1))

    {:ok, staged} =
      Configuration.stage(
        c.scope,
        c.mission,
        %{summary: "Edit"},
        for(id <- ids, do: override(id, "ttc", ["s1"]))
      )

    {result, queries} = count(fn -> submit(c, staged) end)
    assert {:ok, %{state: :applied}} = result
    queries
  end

  defp override(id, rule, stations),
    do: %{
      kind: "spacecraft_override",
      action: :update,
      entity_id: id,
      changes: [edit_value(%{"value" => stations, "reason" => "Because"}, rule)]
    }

  defp edit_value(value, rule \\ "ttc"),
    do: %{path: "routing/#{rule}/excluded_stations", value: value}

  defp fresh(prefix) do
    %{organization_id: org, mission_id: mission} = configuration_mission(prefix)
    %{org: org, mission: mission, scope: member_scope(org, :organization_admin, "Mira")}
  end

  defp adds(n, first_scid),
    do:
      for(
        i <- 0..(n - 1),
        do: %{
          kind: "spacecraft",
          action: :create,
          document: spacecraft_doc("Craft #{first_scid + i}", first_scid + i)
        }
      )

  defp apply_ops(c, summary, ops) do
    {:ok, staged} = Configuration.stage(c.scope, c.mission, %{summary: summary}, ops)
    {:ok, %{state: :applied}} = submit(c, staged)
    staged.entity_ids
  end

  defp submit(c, staged) do
    Configuration.submit(c.scope, c.mission, staged.change_set_id, %{
      reason: "Batched overrides test",
      expected_version: staged.version,
      acknowledged_holds: true
    })
  end

  defp count(fun) do
    test_pid = self()
    handler = "batched-overrides-#{System.unique_integer([:positive])}"
    counter = :counters.new(1, [])

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measurements, _metadata, _config ->
        if self() == test_pid, do: :counters.add(counter, 1, 1)
      end,
      nil
    )

    try do
      {fun.(), :counters.get(counter, 1)}
    after
      :telemetry.detach(handler)
    end
  end
end

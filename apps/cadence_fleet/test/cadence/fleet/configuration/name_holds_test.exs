defmodule Cadence.Fleet.Configuration.NameHoldsTest do
  @moduledoc """
  QA-5004 (R70, DEC-T5-5): a spacecraft name that exists in the mission is a HOLD from the dry run,
  never a refusal; a SCID that exists is an error, whichever page of the fleet it is on.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  import Cadence.ActivationGovernanceFixtures, only: [with_approval_required: 1]

  alias Cadence.Fleet.Configuration
  alias Cadence.Fleet.Spacecraft.ConfigKinds.NameHolds

  setup do
    on_exit(with_approval_required(false))
    %{organization_id: org, mission_id: mission} = configuration_mission("namehold")
    %{org: org, mission: mission, scope: member_scope(org, :organization_admin, "Mira")}
  end

  test "a create named like a live craft is a HOLD naming that craft's Name and SCID", c do
    apply_ops(c, [create_op("VEGA-12", 1023)])

    assert {:ok, %{verdict: :hold, checks: checks}} = preview(c, [create_op("VEGA-12", 7)])
    assert [item] = hold_items(checks)

    assert %{reason: :spacecraft_name_exists, blocking: false, sentence: sentence} = item
    assert sentence == "Another spacecraft in this mission is named VEGA-12 (SCID 1023)."

    assert %{existing: %{name: "VEGA-12", scid: 1023, archived: false, in_set: false}} =
             item.details

    assert Enum.find(checks, &(&1.key == "validation")).verdict == :go
  end

  test "the match ignores case and surrounding space", c do
    apply_ops(c, [create_op("Vega-12", 5)])
    assert {:ok, %{verdict: :hold}} = preview(c, [create_op("  VEGA-12 ", 6)])
  end

  test "an archived craft is named as archived", c do
    [id] = apply_ops(c, [create_op("Old", 9)])
    apply_ops(c, [%{kind: "spacecraft", action: :delete, entity_id: id}])

    assert {:ok, %{checks: checks}} = preview(c, [create_op("Old", 10)])
    assert [%{sentence: sentence}] = hold_items(checks)
    assert sentence == "Another spacecraft in this mission is named Old (SCID 9) (archived)."
  end

  test "two creates with one name hold each other; a distinct name raises nothing", c do
    assert {:ok, %{verdict: :hold, checks: checks}} =
             preview(c, [create_op("Twin", 1), create_op("Twin", 2), create_op("Solo", 3)])

    assert [
             %{details: %{existing: %{in_set: true, scid: 2}}},
             %{details: %{existing: %{scid: 1}}}
           ] =
             hold_items(checks)

    assert {:ok, %{verdict: :go}} = preview(c, [create_op("Solo", 3)])
  end

  test "an edit that keeps its own name, or swaps names inside the set, raises nothing", c do
    [a, b] = apply_ops(c, [create_op("A", 1), create_op("B", 2)])

    assert {:ok, %{verdict: :go}} = preview(c, [rename(a, "a")])
    assert {:ok, %{verdict: :go}} = preview(c, [rename(a, "B"), rename(b, "A")])
    assert {:ok, %{verdict: :hold}} = preview(c, [rename(a, "B")])
  end

  test "a SCID held by a craft beyond the first 50 is an error", c do
    apply_ops(c, for(i <- 1..60, do: create_op("Craft #{i}", i)))

    assert {:ok, %{verdict: :no_go, checks: checks}} = preview(c, [create_op("Fresh", 58)])

    assert %{
             items: [
               %{errors: [%{path: "scid", message: "SCID 58 is already used in this mission"}]}
             ]
           } =
             Enum.find(checks, &(&1.key == "validation"))
  end

  test "holds/3 costs the same statements for 2 names as for 40", c do
    apply_ops(c, [create_op("Seed", 1)])
    entries = fn n -> for i <- 1..n, do: entry("sc-#{i}", "Seed", 100 + i) end

    assert statements(fn -> NameHolds.holds(c.org, c.mission, entries.(2)) end) ==
             statements(fn -> NameHolds.holds(c.org, c.mission, entries.(40)) end)

    assert length(NameHolds.holds(c.org, c.mission, entries.(40))) == 40
  end

  defp entry(id, name, scid),
    do: %{
      kind: "spacecraft",
      op: :create,
      entity_id: id,
      previous: nil,
      proposed: %{"display_name" => name, "scid" => scid}
    }

  defp statements(fun) do
    test_pid = self()
    handler = "name-holds-#{System.unique_integer([:positive])}"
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
      fun.()
      :counters.get(counter, 1)
    after
      :telemetry.detach(handler)
    end
  end

  defp hold_items(checks),
    do: checks |> Enum.find(&(&1.key == "compatibility")) |> Map.fetch!(:items)

  defp preview(c, ops), do: Configuration.preview(c.scope, c.mission, {:ops, ops})

  defp create_op(name, scid),
    do: %{kind: "spacecraft", action: :create, document: spacecraft_doc(name, scid)}

  defp rename(id, name),
    do: %{
      kind: "spacecraft",
      action: :update,
      entity_id: id,
      changes: [%{path: "display_name", value: name}]
    }

  defp apply_ops(c, ops) do
    {:ok, staged} = Configuration.stage(c.scope, c.mission, %{summary: "Seed"}, ops)

    {:ok, %{state: :applied}} =
      Configuration.submit(c.scope, c.mission, staged.change_set_id, %{
        reason: "Name holds test",
        expected_version: staged.version,
        acknowledged_holds: true
      })

    staged.entity_ids
  end
end

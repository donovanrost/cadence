defmodule Cadence.Fleet.ChangeSets.StagingBoundTest do
  @moduledoc """
  QA-12701 (R130): a stored change set holds at most `Limits.max_set_ops/0` ops, so every list
  the preview and review derive from it is finite. A stage past the bound is refused whole, with
  the numbers, and the set is unchanged.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  alias Cadence.Fleet.ChangeSets
  alias Cadence.Fleet.ChangeSets.{Limits, OpRow, Staging}
  alias Cadence.Fleet.Configuration
  alias Cadence.Platform.Repo

  @max Limits.max_set_ops()

  setup do
    %{organization_id: org, mission_id: mission} = configuration_mission("bound")
    %{org: org, mission: mission, scope: member_scope(org, :organization_admin, "Mira")}
  end

  defp stage(c, ops), do: Configuration.stage(c.scope, c.mission, %{summary: "Bound"}, ops)

  # Pads the staged change with unrelated op rows, as if earlier stage calls had added them.
  defp pad(c, staged, count) do
    [%{change_id: change_id, position: position} | _] =
      Repo.all(
        from(op in OpRow,
          where: op.change_set_id == ^staged.change_set_id,
          select: %{change_id: op.change_id, position: op.position}
        )
      )

    rows =
      for i <- 1..count//1 do
        %{
          op_id: "op-pad-#{System.unique_integer([:positive])}-#{i}",
          change_id: change_id,
          change_set_id: staged.change_set_id,
          organization_id: c.org,
          mission_id: c.mission,
          position: position + i,
          kind: "spacecraft",
          entity_id: "pad-#{i}",
          action: "delete",
          payload: %{},
          base: %{},
          touched_paths: []
        }
      end

    rows |> Enum.chunk_every(2_000) |> Enum.each(&Repo.insert_all(OpRow, &1))
  end

  test "the bounds are the decided ones (DEC-ORCH-9)" do
    assert Limits.max_set_ops() == 1_000
    assert Limits.max_rollback_entries() == 1_000
    assert Limits.max_document_paths() == 500
    assert Limits.max_check_items() == 10_000
  end

  test "a set at the bound takes no more; the refusal names the numbers and changes nothing", c do
    {:ok, first} = stage(c, [craft(1)])
    pad(c, first, @max - 2)

    assert {:ok, _staged} = stage(c, [craft(2)])

    assert {:error, {:change_set_full, %{limit: @max, staged: @max, adding: 2}}} =
             stage(c, [craft(3), craft(4)])

    assert {:ok, %{change_set: %{staged_count: 2}}} = {:ok, current(c)}
  end

  test "the set's view says how many ops it holds and the most it holds", c do
    {:ok, _} = stage(c, [craft(1), craft(2)])
    {:ok, _} = stage(c, [craft(3)])
    assert %{change_set: %{staged_count: 2, op_count: 3, op_limit: @max}} = current(c)
  end

  test "a stage that fits the room left is accepted", c do
    {:ok, first} = stage(c, [craft(1)])
    pad(c, first, @max - 3)
    assert {:ok, _} = stage(c, [craft(2), craft(3)])
    assert {:error, {:change_set_full, %{adding: 1}}} = stage(c, [craft(4)])
  end

  test "one call may carry as many ops as a set holds, and no more", c do
    ops = for i <- 1..(@max + 1), do: craft(i)
    assert {:error, {:invalid_op, 0, [%{message: message}]}} = stage(c, ops)
    assert message == "Stage between 1 and #{@max} ops"
    assert {:error, {:invalid_op, 0, _}} = Staging.prepare_ops(c.org, c.mission, ops)
  end

  test "Limits.check_document/1 counts leaf paths: maps nest, lists and scalars are leaves" do
    assert :ok = Limits.check_document(%{"a" => %{"b" => [1, 2, 3], "c" => 1}})
    wide = Map.new(1..Limits.max_document_paths(), &{"f#{&1}", &1})
    assert :ok = Limits.check_document(wide)

    assert {:error, [%{path: "", message: message}]} =
             Limits.check_document(Map.put(wide, "x", 1))

    assert message == "At most #{Limits.max_document_paths()} fields in one document"
  end

  defp craft(i),
    do: %{kind: "spacecraft", action: :create, document: spacecraft_doc("Craft #{i}", 100 + i)}

  defp current(c), do: ChangeSets.current(c.org, c.mission)
end

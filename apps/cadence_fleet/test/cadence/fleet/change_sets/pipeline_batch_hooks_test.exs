defmodule Cadence.Fleet.ChangeSets.PipelineBatchHooksTest do
  @moduledoc """
  QA-13401 (R136): the optional `effect_batch/4` and `prepare_run/3` of a `ConfigKind`. A kind that
  describes effects runs in batches only when it can describe them for a batch; `prepare_run/3`
  is called once, before the first op, with every op of the kind; a kind without them is run as
  it was.
  """
  use ExUnit.Case, async: false

  alias Cadence.Fleet.ChangeSets.Pipeline

  defmodule Batched do
    @moduledoc false
    def kind, do: "hook_batched"
    def load(_org, _mission, _ids), do: %{}
    def runtime_impact(_action, _previous, _proposed), do: :none
    def batchable?(_op), do: true
    def load_batch(_org, _mission, ids), do: {Map.new(ids, &{&1, nil}), :context}

    def prepare_run(_org, _mission, ops) do
      send(self(), {:prepare_run, Enum.map(ops, & &1.entity_id)})
      :ok
    end

    def effect(_org, _mission, _action, id, _previous, _proposed, _options) do
      send(self(), {:effect, id})
      nil
    end

    def effect_batch(_org, _mission, transitions, :context) do
      send(self(), {:effect_batch, Enum.map(transitions, & &1.id)})
      Map.new(transitions, &{&1.id, %{changes: 1, keeps: []}})
    end

    def write_batch(_org, _mission, transitions, :context) do
      send(self(), {:write_batch, Enum.map(transitions, & &1.id)})
      {:ok, Enum.map(transitions, fn %{proposed: doc} -> {:ok, doc} end)}
    end
  end

  # `effect/7` and nothing for a batch: it runs one op at a time, as before.
  defmodule EffectOnly do
    @moduledoc false
    def kind, do: "hook_effect_only"
    def load(_org, _mission, _ids), do: %{}
    def runtime_impact(_action, _previous, _proposed), do: :none
    def batchable?(_op), do: true
    def load_batch(_org, _mission, ids), do: {Map.new(ids, &{&1, nil}), nil}
    def write_batch(_org, _mission, _transitions, _context), do: raise("not a batch")
    def validate(_org, _mission, _action, _id, _previous, _proposed), do: :ok

    def effect(_org, _mission, _action, id, _previous, _proposed, _options) do
      send(self(), {:effect_single, id})
      %{changes: 1, keeps: []}
    end

    def write(_org, _mission, _action, _id, _previous, proposed, _options),
      do: {:ok, proposed, []}
  end

  defmodule Participant do
    @moduledoc false
    def key, do: :pipeline_batch_hooks

    def config_kinds do
      [
        {Cadence.Fleet.ChangeSets.PipelineBatchHooksTest.Batched, :entity},
        {Cadence.Fleet.ChangeSets.PipelineBatchHooksTest.EffectOnly, :entity}
      ]
    end
  end

  setup do
    previous = Application.get_env(:cadence_fleet, :activation_participants, [])
    Application.put_env(:cadence_fleet, :activation_participants, previous ++ [Participant])
    on_exit(fn -> Application.put_env(:cadence_fleet, :activation_participants, previous) end)
  end

  test "a kind with effect_batch/4 runs in batches: one prepare, one effect call, one write" do
    ops = [op("hook_batched", "a"), op("hook_batched", "b"), op("hook_batched", "c")]

    result = Pipeline.run("org", "mission", 1, ops)

    assert_received {:prepare_run, ["a", "b", "c"]}
    assert_received {:effect_batch, ["a", "b", "c"]}
    assert_received {:write_batch, ["a", "b", "c"]}
    refute_received {:effect, _}
    refute_received {:prepare_run, _}

    assert [%{op_id: "op-a"}, %{op_id: "op-b"}, %{op_id: "op-c"}] = result.effects
    assert Enum.map(result.entries, & &1.entity_id) == ["a", "b", "c"]
  end

  test "prepare_run sees every op of the kind, even those of later runs" do
    ops = [
      op("hook_batched", "a"),
      op("hook_effect_only", "x"),
      op("hook_batched", "b")
    ]

    Pipeline.run("org", "mission", 1, ops)

    assert_received {:prepare_run, ["a", "b"]}
    refute_received {:prepare_run, _}
    assert_received {:write_batch, ["a"]}
    assert_received {:write_batch, ["b"]}
  end

  test "a kind with effect/7 and no effect_batch/4 is run one op at a time" do
    ops = [op("hook_effect_only", "x"), op("hook_effect_only", "y")]

    result = Pipeline.run("org", "mission", 1, ops)

    assert_received {:effect_single, "x"}
    assert_received {:effect_single, "y"}
    refute_received {:prepare_run, _}
    assert length(result.effects) == 2
  end

  defp op(kind, id) do
    %{
      op_id: "op-#{id}",
      change_id: "change-#{id}",
      kind: kind,
      entity_id: id,
      action: "create",
      payload: %{"document" => %{"name" => id}},
      base: %{},
      touched_paths: []
    }
  end
end

defmodule Cadence.Fleet.ChangeSets.PipelinePreparedLoadTest do
  @moduledoc """
  QA-MS3b03 (R148): a kind whose `prepare_run/3` answers `{:ok, prepared}` has already read the
  entities it locked; its first run takes them from that (`load_batch/4`) and reads nothing. The
  answer serves one step only: any later step, a repeated edit of an entity or a later run, loads
  again (`load_batch/3`), because an earlier step may have written.
  """
  use ExUnit.Case, async: false

  alias Cadence.Fleet.ChangeSets.Pipeline

  defmodule Prepared do
    @moduledoc false
    def kind, do: "hook_prepared"
    def load(_org, _mission, _ids), do: %{}
    def runtime_impact(_action, _previous, _proposed), do: :none
    def batchable?(_op), do: true

    def prepare_run(_org, _mission, ops) do
      {:ok, %{ids: Enum.map(ops, & &1.entity_id)}}
    end

    def load_batch(_org, _mission, ids) do
      send(self(), {:load_batch, ids})
      {Map.new(ids, &{&1, nil}), :read}
    end

    def load_batch(_org, _mission, ids, %{ids: prepared}) do
      send(self(), {:load_batch_prepared, ids, prepared})
      {Map.new(ids, &{&1, nil}), :prepared}
    end

    def write_batch(_org, _mission, transitions, context) do
      send(self(), {:write_batch, Enum.map(transitions, & &1.id), context})
      {:ok, Enum.map(transitions, fn %{proposed: doc} -> {:ok, doc} end)}
    end
  end

  defmodule Participant do
    @moduledoc false
    def key, do: :pipeline_prepared_load

    def config_kinds,
      do: [{Cadence.Fleet.ChangeSets.PipelinePreparedLoadTest.Prepared, :entity}]
  end

  setup do
    previous = Application.get_env(:cadence_fleet, :activation_participants, [])
    Application.put_env(:cadence_fleet, :activation_participants, previous ++ [Participant])
    on_exit(fn -> Application.put_env(:cadence_fleet, :activation_participants, previous) end)
  end

  test "the first run loads from what prepare_run read; a repeated edit loads again" do
    ops = [op("a"), op("b"), op("a")]

    Pipeline.run("org", "mission", 1, ops)

    assert_received {:load_batch_prepared, ["a", "b"], ["a", "b", "a"]}
    assert_received {:write_batch, ["a", "b"], :prepared}
    assert_received {:load_batch, ["a"]}
    assert_received {:write_batch, ["a"], :read}
    refute_received {:load_batch_prepared, _, _}
  end

  defp op(id) do
    %{
      op_id: "op-#{id}-#{System.unique_integer([:positive])}",
      change_id: "change-#{id}",
      kind: "hook_prepared",
      entity_id: id,
      action: "create",
      payload: %{"document" => %{"name" => id}},
      base: %{},
      touched_paths: []
    }
  end
end

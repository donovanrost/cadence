defmodule Cadence.Workspace.Dashboards.RuntimeInvalidation.CoalescerTest do
  use ExUnit.Case, async: true

  alias Cadence.Telemetry.Storage.Contracts.ObservationsCommitted
  alias Cadence.Workspace.Dashboards.RuntimeInvalidation.Coalescer

  @t0 ~U[2026-12-18 10:00:00Z]

  defp fact(overrides \\ []) do
    struct!(
      ObservationsCommitted,
      Keyword.merge(
        [
          organization_id: "org",
          mission_id: "mission",
          data_source_id: "source",
          binding_id: "binding",
          realm: :flight,
          replay_run_id: nil,
          observable_ids: ["a"],
          spacecraft_ids: ["sc-1"],
          time_ranges: [%{axis: :generation_time, from: @t0, to: @t0}],
          evidence_ref: %{kind: "w", n: 1},
          committed_at: @t0
        ],
        overrides
      )
    )
  end

  test "the first fact of a key opens a batch, later ones fold into it" do
    {acc, :new_key} = Coalescer.add(Coalescer.new(), fact())

    {acc, :pending} =
      Coalescer.add(acc, fact(observable_ids: ["b", "a"], spacecraft_ids: ["sc-2"]))

    assert {:ok, batch} = Coalescer.fetch(acc, Coalescer.key(fact()))
    assert batch.facts == 2
    assert batch.observable_ids == ["a", "b"]
    assert batch.spacecraft_ids == ["sc-1", "sc-2"]
  end

  test "different source keys stay apart" do
    {acc, :new_key} = Coalescer.add(Coalescer.new(), fact())
    {acc, :new_key} = Coalescer.add(acc, fact(binding_id: "other"))
    assert length(Coalescer.keys(acc)) == 2
  end

  test ":all absorbs the spacecraft of the batch, whatever order the facts arrive" do
    {acc, _} = Coalescer.add(Coalescer.new(), fact(spacecraft_ids: :all))
    {acc, _} = Coalescer.add(acc, fact(spacecraft_ids: ["sc-1"]))
    assert {:ok, %{spacecraft_ids: :all}} = Coalescer.fetch(acc, Coalescer.key(fact()))

    {acc, _} = Coalescer.add(Coalescer.new(), fact(spacecraft_ids: ["sc-1"]))
    {acc, _} = Coalescer.add(acc, fact(spacecraft_ids: :all))
    assert {:ok, %{spacecraft_ids: :all}} = Coalescer.fetch(acc, Coalescer.key(fact()))
  end

  test "a union past the spacecraft cap becomes :all" do
    max = ObservationsCommitted.max_spacecraft_ids()
    ids = for n <- 1..max, do: "sc-#{n}"
    {acc, _} = Coalescer.add(Coalescer.new(), fact(spacecraft_ids: ids))
    assert {:ok, %{spacecraft_ids: listed}} = Coalescer.fetch(acc, Coalescer.key(fact()))
    assert length(listed) == max

    {acc, _} = Coalescer.add(acc, fact(spacecraft_ids: ["one-more"]))
    assert {:ok, %{spacecraft_ids: :all}} = Coalescer.fetch(acc, Coalescer.key(fact()))
  end

  test "time ranges keep one hull per axis" do
    at = fn s -> DateTime.add(@t0, s) end

    {acc, _} =
      Coalescer.add(
        Coalescer.new(),
        fact(
          time_ranges: [
            %{axis: :generation_time, from: at.(10), to: at.(20)},
            %{axis: :receipt_time, from: at.(11), to: at.(21)}
          ]
        )
      )

    {acc, _} =
      Coalescer.add(
        acc,
        fact(time_ranges: [%{axis: :generation_time, from: at.(5), to: at.(15)}])
      )

    assert {:ok, %{time_ranges: ranges}} = Coalescer.fetch(acc, Coalescer.key(fact()))

    assert ranges == [
             %{axis: :generation_time, from: at.(5), to: at.(20)},
             %{axis: :receipt_time, from: at.(11), to: at.(21)}
           ]
  end

  test "the batch keeps the last evidence and the latest commit time" do
    {acc, _} = Coalescer.add(Coalescer.new(), fact(committed_at: DateTime.add(@t0, 9)))
    {acc, _} = Coalescer.add(acc, fact(evidence_ref: %{n: 2}, committed_at: @t0))
    assert {:ok, batch} = Coalescer.fetch(acc, Coalescer.key(fact()))
    assert batch.evidence_ref == %{n: 2}
    assert batch.committed_at == DateTime.add(@t0, 9)
  end

  test "a batch stays until it is dropped, so a failed flush can retry it with later facts" do
    key = Coalescer.key(fact())
    {acc, _} = Coalescer.add(Coalescer.new(), fact())
    assert {:ok, _batch} = Coalescer.fetch(acc, key)
    assert {:ok, _batch} = Coalescer.fetch(acc, key)

    {acc, :pending} = Coalescer.add(acc, fact(observable_ids: ["late"]))
    assert {:ok, %{observable_ids: ["a", "late"]}} = Coalescer.fetch(acc, key)

    acc = Coalescer.drop(acc, key)
    assert :error = Coalescer.fetch(acc, key)
    assert {_acc, :new_key} = Coalescer.add(acc, fact())
  end
end

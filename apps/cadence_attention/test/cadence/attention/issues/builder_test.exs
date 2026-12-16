defmodule Cadence.Attention.Issues.BuilderTest do
  use ExUnit.Case, async: true

  alias Cadence.Attention.Issues
  alias Cadence.Attention.Issues.Contracts.{Action, Query}

  @now ~U[2026-12-01 12:00:00Z]
  @query %Query{scope: nil, organization_id: "org", mission_id: "mission", now: @now}

  defmodule Plain do
    @moduledoc false
    def source, do: "plain"
    def actions, do: []
  end

  defmodule Ranked do
    @moduledoc false
    def source, do: "ranked"
    def actions, do: [%Action{name: :acknowledge}]
    def rank(%{urgent: true}, _now), do: {1, :critical, nil}
    def rank(_item, _now), do: {2, :caution, nil}
    def cause_key(item), do: "cause:#{item.id}"
    def supersedes(_item), do: ["other"]
    def wire_keys, do: [:reason, :count]
  end

  defp item(source, fields \\ %{}) do
    Map.merge(
      %{id: "i1", source: source, state: "open", raised_at: @now, acknowledged_by: nil},
      fields
    )
  end

  test "no items, no issues" do
    assert Issues.build(Plain, [], @query) == []
  end

  test "a source without a rank is one P2 caution issue with no due time" do
    [issue] =
      Issues.build(
        Plain,
        [item("plain", %{spacecraft_ids: ["sc-1", nil], starts_at: @now})],
        @query
      )

    assert %{
             source: "plain",
             key: "i1",
             id: "attention:plain:i1",
             kind: :attention,
             priority: 2,
             state: :caution,
             due_at: nil,
             since: @now,
             cause_key: "plain:i1",
             supersedes: [],
             spacecraft_ids: ["sc-1"],
             acknowledged?: false,
             pass_refs: %{reservation_id: nil, scheduled_contact_id: nil},
             actions: []
           } = issue
  end

  test "a source's own rank, cause, supersession and wire keys apply" do
    [urgent, calm] =
      Issues.build(
        Ranked,
        [
          item("ranked", %{urgent: true, reason: "r", count: 3, hidden: 1}),
          item("ranked", %{id: "i2", state: "acknowledged"})
        ],
        @query
      )

    assert {urgent.priority, urgent.state, calm.priority} == {1, :critical, 2}
    assert urgent.cause_key == "cause:i1"
    assert urgent.supersedes == ["other"]
    assert urgent.actions == [:acknowledge]
    assert calm.acknowledged?

    assert %{reason: "r", count: 3} = urgent.fields.attention
    refute Map.has_key?(urgent.fields.attention, :hidden)
    assert urgent.fields.item.hidden == 1
  end

  test "the wire object carries the shared keys, no station and the provider the source names" do
    [issue] =
      Issues.build(
        Plain,
        [item("plain", %{conflict: "c", provider_id: "northlight"})],
        @query,
        providers: %{"northlight" => %{id: "northlight", name: "Northlight"}}
      )

    assert %{
             id: "i1",
             source: "plain",
             conflict: "c",
             state: "open",
             contact_id: nil,
             reservation_id: nil,
             station: %{ref: nil, id: nil, code: nil, name: nil},
             provider: %{id: "northlight", name: "Northlight"},
             release: nil
           } = issue.fields.attention

    [unnamed] = Issues.build(Plain, [item("plain", %{provider_id: "gone"})], @query)
    assert unnamed.fields.attention.provider == %{id: "gone", name: nil}

    [none] = Issues.build(Plain, [item("plain")], @query)
    assert none.fields.attention.provider == %{id: nil, name: nil}
  end

  test "assemble ranks by the given default and wraps the object the source built" do
    issue =
      Issues.assemble(Plain, item("plain"), %{custom: true}, @now, fn _item, _now ->
        {1, :critical, @now}
      end)

    assert {issue.priority, issue.state, issue.due_at} == {1, :critical, @now}
    assert issue.fields.attention == %{custom: true}
    assert Issues.item_id(item("plain")) == "attention:plain:i1"
  end
end

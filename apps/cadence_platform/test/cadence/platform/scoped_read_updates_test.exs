defmodule Cadence.Platform.ScopedReadUpdatesTest do
  # The broker is one named process for the node, shared with every test that publishes.
  use ExUnit.Case, async: false

  alias Cadence.Platform.ScopedReadUpdates

  @org "org-1"
  @mission "mission-1"

  setup do
    if is_nil(Process.whereis(Cadence.PubSub)),
      do: start_supervised!({Phoenix.PubSub, name: Cadence.PubSub})

    :ok
  end

  defp received, do: receive_all([])

  defp receive_all(messages) do
    receive do
      message -> receive_all([message | messages])
    after
      0 -> Enum.reverse(messages)
    end
  end

  test "a change to one group reaches the mission topic, with its scope" do
    ScopedReadUpdates.subscribe(:commanding_changed, @org, @mission)
    :ok = ScopedReadUpdates.publish(:commanding_changed, @org, @mission, {:group, "cg-1"})

    # The mission topic (this process) gets it; so would a subscriber of group cg-1.
    assert received() == [{:commanding_changed, @org, @mission, {:group, "cg-1"}}]
  end

  test "a group subscriber gets its group's changes and the ones that cannot say, not others" do
    :ok = ScopedReadUpdates.subscribe_group(:commanding_changed, @org, @mission, "cg-1")

    :ok = ScopedReadUpdates.publish(:commanding_changed, @org, @mission, {:group, "cg-2"})
    :ok = ScopedReadUpdates.publish(:commanding_changed, @org, @mission, {:group, "cg-1"})
    :ok = ScopedReadUpdates.publish(:commanding_changed, @org, @mission, :all)
    :ok = ScopedReadUpdates.publish(:commanding_changed, @org, "other-mission", {:group, "cg-1"})

    assert received() == [
             {:commanding_changed, @org, @mission, {:group, "cg-1"}},
             {:commanding_changed, @org, @mission, :all}
           ]
  end

  test "publishing a scoped event without a scope says it cannot say" do
    :ok = ScopedReadUpdates.subscribe_group(:commanding_changed, @org, @mission, "cg-1")
    :ok = ScopedReadUpdates.publish(:commanding_changed, @org, @mission)

    assert received() == [{:commanding_changed, @org, @mission, :all}]
  end

  test "publish_result announces an ok result with its scope, and nothing for an error" do
    ScopedReadUpdates.subscribe(:commanding_changed, @org, @mission)

    assert {:ok, 1} =
             ScopedReadUpdates.publish_result(
               {:ok, 1},
               :commanding_changed,
               @org,
               @mission,
               {:group, "cg-1"}
             )

    assert {:error, :nope} =
             ScopedReadUpdates.publish_result(
               {:error, :nope},
               :commanding_changed,
               @org,
               @mission,
               {:group, "cg-1"}
             )

    assert received() == [{:commanding_changed, @org, @mission, {:group, "cg-1"}}]
  end

  test "other events keep their three-element message and their one topic" do
    ScopedReadUpdates.subscribe(:contacts_changed, @org, @mission)
    :ok = ScopedReadUpdates.publish(:contacts_changed, @org, @mission)

    assert received() == [{:contacts_changed, @org, @mission}]
  end

  test "a group's scope is its id, or `:ungrouped` for something that has no group" do
    assert ScopedReadUpdates.group_scope("cg-1") == {:group, "cg-1"}
    assert ScopedReadUpdates.group_scope(nil) == :ungrouped
  end

  test "the scopes of a batch of requests: their groups once, and whether some have none" do
    assert ScopedReadUpdates.scopes_of(["b", "a", "b"]) == [{:groups, ["a", "b"]}]
    assert ScopedReadUpdates.scopes_of(["a", nil]) == [{:groups, ["a"]}, :ungrouped]
    assert ScopedReadUpdates.scopes_of([nil, nil]) == [:ungrouped]
    assert ScopedReadUpdates.scopes_of([]) == []
  end

  test "a change to several groups wakes each of them and the mission once, not the others" do
    ScopedReadUpdates.subscribe(:commanding_changed, @org, @mission)
    :ok = ScopedReadUpdates.subscribe_group(:commanding_changed, @org, @mission, "cg-1")

    :ok =
      ScopedReadUpdates.publish(:commanding_changed, @org, @mission, {:groups, ["cg-1", "cg-3"]})

    # The mission topic and the group topic of cg-1 are two deliveries to this process.
    scope = {:groups, ["cg-1", "cg-3"]}
    assert received() == List.duplicate({:commanding_changed, @org, @mission, scope}, 2)
  end

  test "a change to requests in no group goes to the mission topic only" do
    ScopedReadUpdates.subscribe(:commanding_changed, @org, @mission)
    :ok = ScopedReadUpdates.subscribe_group(:commanding_changed, @org, @mission, "cg-1")

    :ok = ScopedReadUpdates.publish(:commanding_changed, @org, @mission, [:ungrouped])

    assert received() == [{:commanding_changed, @org, @mission, :ungrouped}]
  end
end

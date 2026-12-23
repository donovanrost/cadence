defmodule Cadence.Workspace.FleetStatus.QueueSourceTest do
  use ExUnit.Case, async: true

  alias Cadence.Attention.Issues.Contracts.Issue
  alias Cadence.Attention.Issues.Merge
  alias Cadence.Workspace.FleetStatus.QueueSource

  @now ~U[2026-11-08 02:41:17Z]

  # What `FleetStatus.freshness/3` reads for one plane: the count, the earliest receipt, the page.
  defp plane(plane, ids, opts \\ []) do
    %{
      plane: plane,
      count: Keyword.get(opts, :count, length(ids)),
      since: Keyword.get(opts, :since, ago(60)),
      ids: ids
    }
  end

  defp ago(seconds), do: DateTime.add(@now, -seconds)

  test "stale spacecraft group by plane (P2); never heard ones are one P3 issue" do
    issues =
      %{
        stale: [plane(2, ["s1", "s2"], since: ago(4_000)), plane(nil, ["s3"])],
        never_heard: %{count: 1, ids: ["n1"]}
      }
      |> QueueSource.build()
      |> Merge.merge()

    assert Enum.map(issues, & &1.id) == ["stale:plane:2", "stale:plane:none", "never_heard"]

    [plane2, none, never] = issues
    assert %{priority: 2, state: :stale, count: 2, since: since} = plane2
    assert since == ago(4_000)
    assert plane2.fields.plane == 2
    assert plane2.spacecraft_ids == ["s1", "s2"]
    assert none.spacecraft_ids == ["s3"]
    assert %{priority: 3, state: :off, count: 1, member_count: 1, spacecraft_ids: ["n1"]} = never
  end

  test "a fleet that is all fresh raises nothing" do
    assert QueueSource.build(%{stale: [], never_heard: %{count: 0, ids: []}}) == []
  end

  describe "a group larger than a page" do
    test "stale carries the page the store read and the total it counted" do
      page = for n <- 25..16//-1, do: "s#{n}"

      [issue] =
        QueueSource.build(%{
          stale: [plane(1, page, count: 25, since: ago(1_025))],
          never_heard: %{count: 0, ids: []}
        })

      assert issue.count == 25
      assert issue.member_count == 25
      assert Issue.member_count(issue) == 25
      assert issue.spacecraft_ids == page
      assert length(issue.spacecraft_ids) == Issue.member_page_size()
      assert issue.since == ago(1_025)
    end

    test "never heard carries the page the store read and the total it counted" do
      ids = for n <- 1..10, do: "n#{n}"

      assert [%{count: 312, member_count: 312, spacecraft_ids: ^ids}] =
               QueueSource.build(%{stale: [], never_heard: %{count: 312, ids: ids}})
    end
  end
end

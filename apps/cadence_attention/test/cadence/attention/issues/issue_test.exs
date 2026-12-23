defmodule Cadence.Attention.Issues.Contracts.IssueTest do
  use ExUnit.Case, async: true

  alias Cadence.Attention.Issues.Contracts.Issue

  defp issue(fields),
    do:
      struct!(
        Issue,
        [source: "s", key: "k", id: "k", kind: :x, priority: 2, state: :caution] ++ fields
      )

  test "members/2 keeps the first page in the order given and counts all of them" do
    ranked = for n <- 1..312, do: "sc-#{n}"

    assert %{spacecraft_ids: page, member_count: 312} = Issue.members(ranked)
    assert page == Enum.take(ranked, Issue.member_page_size())
  end

  test "members/2 under a page carries them all" do
    assert %{spacecraft_ids: ["a", "b"], member_count: 2} = Issue.members(["a", "b"])
    assert %{spacecraft_ids: [], member_count: 0} = Issue.members([])
  end

  test "members/2 takes the total a source counted when it read only a page" do
    page = for n <- 1..10, do: "sc-#{n}"
    assert %{spacecraft_ids: ^page, member_count: 500} = Issue.members(page, 500)
  end

  test "member_count/1 is the count when set, else the craft the issue carries" do
    assert Issue.member_count(issue(spacecraft_ids: ["a", "b"])) == 2
    assert Issue.member_count(issue(spacecraft_ids: ["a"], member_count: 40)) == 40
    assert Issue.member_count(issue([])) == 0
  end
end

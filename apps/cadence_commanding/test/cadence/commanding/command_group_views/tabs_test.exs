defmodule Cadence.Commanding.CommandGroupViews.TabsTest do
  @moduledoc """
  R55 (QA-2414): the Commands tabs are the server's. Over a mission of groups in every state, the
  count of each tab and the groups its page lists are the projection's: every group read through
  `CommandGroupViews.rows/4` (its `awaiting_me`, its `finished`), classified by the console's rule.
  A page holds fewer groups than the tab, so the tab's count says what the page cannot.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Commanding.CommandGroupViews
  alias Cadence.Commanding.CommandGroupViews.{Rows, Tabs}
  alias Cadence.GroupStageFixtures, as: Stages

  @viewer "approver"
  @ended ~w(rejected sent_back aborted)a

  setup do
    c = Stages.scope!()

    # Pending groups: mine to approve (any approver, or named me), not mine (named another,
    # requested by me); oldest first by `requested_at`.
    pending(c, 40, [])
    pending(c, 30, approver: @viewer)
    pending(c, 20, approver: "someone-else")
    pending(c, 10, requested_by: @viewer)

    # Queued groups: one open member (queued for AOS, radiating, uncertain), or every member final.
    queued(c, 50, [%{lifecycle: :queued, entry: :pending}])
    queued(c, 60, [%{lifecycle: :queued, entry: :release_pending}])
    queued(c, 70, [%{lifecycle: :released, attempt: {:release_uncertain, nil}}])
    queued(c, 80, [%{lifecycle: :released, attempt: {:released, :pending}}])

    queued(c, 90, [
      %{lifecycle: :released, attempt: {:released, :satisfied}, verifiers: [:satisfied]}
    ])

    queued(c, 100, [%{lifecycle: :released, attempt: {:released, :failed}}])
    queued(c, 110, [%{lifecycle: :canceled}, %{lifecycle: :rejected}])
    # Final members and one open one in another target: the group is open.
    queued(c, 120, [
      %{lifecycle: :released, attempt: {:released, :satisfied}, verifiers: [:satisfied]},
      %{lifecycle: :queued, entry: :pending}
    ])

    for {state, at} <- Enum.zip(@ended, [130, 140, 150]),
        do: Stages.group!(c, 1, state: state, requested_at: at)

    c
  end

  defp pending(c, at, opts) do
    group = Stages.group!(c, 1, [state: :approval_pending, requested_at: at] ++ opts)
    Stages.member!(c, group, 0, 0, %{lifecycle: :approval_pending})
    group
  end

  # One target per member spec.
  defp queued(c, at, members) do
    group = Stages.group!(c, length(members), requested_at: at)
    members |> Enum.with_index() |> Enum.each(fn {m, i} -> Stages.member!(c, group, i, 0, m) end)
    group
  end

  # The projection: every group of the mission as the list reads it, classified by the rule the
  # console held before the server decided it.
  defp projection(c) do
    groups = Rows.list(c.org, c.mission, limit: 1_000)
    rows = CommandGroupViews.rows(c.org, c.mission, groups, @viewer)

    for tab <- Tabs.tabs(), into: %{} do
      {tab, rows |> Enum.filter(&in_tab?(&1, tab)) |> Enum.map(& &1.id)}
    end
  end

  defp in_tab?(row, :awaiting), do: row.awaiting_me
  defp in_tab?(row, :pending), do: row.state == :approval_pending
  defp in_tab?(row, :queued), do: row.state == :queued and row.finished == false
  defp in_tab?(row, :closed), do: row.state in @ended or row.finished == true

  defp page(c, tab, opts \\ []) do
    {:ok, page} =
      CommandGroupViews.page(
        c.org,
        c.mission,
        @viewer,
        Keyword.merge([tab: tab, limit: 1_000], opts)
      )

    page
  end

  test "the counts are the projection's over every group", c do
    expected = projection(c)
    counts = Tabs.counts(c.org, c.mission, @viewer)

    for tab <- Tabs.tabs(), do: assert(counts[tab] == length(expected[tab]), "tab #{tab}")

    # The mixture reaches every tab and keeps them different, so the equality means something.
    assert counts == %{awaiting: 2, pending: 4, queued: 5, closed: 6}
  end

  test "a tab lists the projection's groups, the GO queue oldest first", c do
    expected = projection(c)

    for tab <- Tabs.tabs() do
      ids = c |> page(tab) |> Map.fetch!(:groups) |> Enum.map(& &1.id)
      assert Enum.sort(ids) == Enum.sort(expected[tab]), "tab #{tab}"
    end

    awaiting = c |> page(:awaiting) |> Map.fetch!(:groups)
    assert awaiting == Enum.sort_by(awaiting, & &1.requested_at, {:asc, DateTime})
    pending = c |> page(:pending) |> Map.fetch!(:groups)
    assert pending == Enum.sort_by(pending, & &1.requested_at, {:desc, DateTime})
  end

  test "a group awaiting the viewer on a later page is counted and found by paging", c do
    expected = projection(c)
    first = page(c, :awaiting, limit: 1)
    assert [%{awaiting_me: true}] = first.groups
    assert first.next_cursor

    second = page(c, :awaiting, limit: 1, cursor: first.next_cursor)
    assert [%{awaiting_me: true}] = second.groups
    assert second.next_cursor == nil

    paged = Enum.map(first.groups ++ second.groups, & &1.id)

    assert paged ==
             expected.awaiting |> Enum.sort_by(&Enum.find_index(paged, fn id -> id == &1 end))

    assert Tabs.counts(c.org, c.mission, @viewer).awaiting == 2
  end

  test "what awaits a viewer is theirs to decide: not their own request, not another's named approval",
       c do
    # "requester" asked for three of the four and is named on none: only the one "approver" asked for.
    assert %{awaiting: 1, pending: 4} = Tabs.counts(c.org, c.mission, "requester")
    assert %{awaiting: 0, pending: 4} = Tabs.counts(c.org, c.mission, nil)
    assert {:ok, %{groups: []}} = CommandGroupViews.page(c.org, c.mission, nil, tab: :awaiting)
  end
end

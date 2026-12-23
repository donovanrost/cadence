defmodule Cadence.Commanding.CommandGroupViews.PageTest do
  @moduledoc """
  A group's targets and events, filtered and paged in SQL: order and cursor, the filtered total,
  the bound cursor, and the revision a live client refetches on.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Commanding.CommandGroupViews.Page
  alias Cadence.GroupStageFixtures, as: Stages

  @targets 25
  @events 60

  setup do
    c = Stages.scope!()
    group = Stages.group!(c, @targets)

    # Stages cycle queued_for_contact, verified, release_failed by index; targets 0, 9 and 18
    # wait on a lane held by another group's uncertain release (so they are blocked).
    for i <- 0..(@targets - 1) do
      lane = if i in [0, 9, 18], do: "lane-held", else: "lane-#{i}"

      case rem(i, 3) do
        0 ->
          Stages.member!(c, group, i, 0, %{lane: lane})

        1 ->
          Stages.member!(c, group, i, 0, %{
            lane: lane,
            entry: :released,
            attempt: {:released, :satisfied}
          })

        2 ->
          Stages.member!(c, group, i, 0, %{lane: lane, attempt: {:release_failed, nil}})
      end
    end

    ahead = Stages.group!(c, 1)
    Stages.member!(c, ahead, 0, 0, %{lane: "lane-held", attempt: {:release_uncertain, nil}})

    for i <- 1..@events do
      Stages.event!(group, if(rem(i, 10) == 0, do: :hold_acknowledged, else: :member_failed), i)
    end

    Map.put(c, :group, group)
  end

  defp targets(c, params), do: Page.targets(c.org, c.mission, c.group, params)
  defp events(c, params), do: Page.events(c.mission, c.group, params)

  defp all_targets(c, params, acc \\ []) do
    {:ok, page} = targets(c, params)
    acc = acc ++ page.targets

    case page.next_cursor do
      nil -> acc
      cursor -> all_targets(c, Map.put(params, "cursor", cursor), acc)
    end
  end

  test "the first page carries the first targets, the latest events and their totals", c do
    view = Page.first(c.org, c.mission, c.group)

    assert length(view.targets) == @targets
    assert hd(view.targets).index == 0

    assert %{total: @targets, next_cursor: nil, revision: revision, unnamed: 0} =
             view.targets_page

    assert is_integer(revision)

    assert length(view.events) == 50
    assert %{total: @events, next_cursor: older} = view.events_page
    assert is_binary(older)
    assert view.withdrawn_after_go == nil
  end

  test "a group within one page has no cursor", c do
    {:ok, page} = events(c, %{"limit" => "200"})
    assert %{total: @events, next_cursor: nil} = page
    assert {:ok, %{total: @targets, next_cursor: nil}} = targets(c, %{})
  end

  test "following the cursor reads every target once, in order, whatever the limit", c do
    for limit <- ["1", "7", "25", "500"] do
      indexes = c |> all_targets(%{"limit" => limit}) |> Enum.map(& &1.index)
      assert indexes == Enum.to_list(0..(@targets - 1)), "limit #{limit}"
    end
  end

  test "stage and q filter the targets, and the total is the filtered one", c do
    assert {:ok, %{total: 8, targets: targets}} =
             targets(c, %{"stage" => "verified", "limit" => "500"})

    assert Enum.all?(targets, &(&1.stage == :verified))

    assert {:ok, %{total: 1, targets: [%{index: 7}]}} =
             targets(c, %{"q" => " sat 7 ", "limit" => "2"})

    assert {:ok, %{total: 6}} = targets(c, %{"q" => "sc-2"})

    assert {:ok, %{total: 4}} =
             targets(c, %{"stage" => "verified,release_failed", "q" => "sc-2"})

    # A limit below the total still counts every match.
    assert {:ok, %{total: 8, targets: [_, _], next_cursor: cursor}} =
             targets(c, %{"stage" => "verified", "limit" => "2"})

    assert is_binary(cursor)
  end

  test "needs_you holds the failed and uncertain targets and the ones blocked on a held lane",
       c do
    # release_failed: 2, 5, ... (8 targets); blocked: 0, 9 and 18, waiting on the held lane.
    {:ok, %{total: total, targets: targets}} =
      targets(c, %{"needs_you" => "true", "limit" => "500"})

    failed = Enum.count(0..(@targets - 1), &(rem(&1, 3) == 2))
    assert total == failed + 3
    assert Enum.all?(targets, &(&1.stage == :release_failed or &1.blocked != nil))

    assert %{blocked: %{reason: :lane_release_uncertain, command_request_id: id}} =
             Enum.find(targets, &(&1.index == 0))

    assert is_binary(id)

    # It combines with the other filters, and pages with a cursor like any other read.
    assert {:ok, %{total: ^failed}} =
             targets(c, %{"needs_you" => "true", "stage" => "release_failed"})

    assert Enum.map(all_targets(c, %{"needs_you" => "true", "limit" => "3"}), & &1.index) ==
             Enum.map(targets, & &1.index)

    assert {:ok, %{total: @targets}} = targets(c, %{"needs_you" => "false"})
    assert {:error, {:invalid_params, %{"needs_you" => _}}} = targets(c, %{"needs_you" => "1"})
  end

  test "events can be read by kind, and a cursor pages the filtered list", c do
    assert {:ok, %{total: 6, events: events, next_cursor: nil}} =
             events(c, %{"kind" => "hold_acknowledged"})

    assert Enum.all?(events, &(&1.kind == :hold_acknowledged))
    assert {:ok, %{total: 54}} = events(c, %{"kind" => "member_failed,note"})
    assert {:ok, %{total: 60}} = events(c, %{"kind" => "member_failed,hold_acknowledged"})

    {:ok, first} = events(c, %{"kind" => "hold_acknowledged", "limit" => "4"})

    {:ok, second} =
      events(c, %{"kind" => "hold_acknowledged", "limit" => "4", "cursor" => first.next_cursor})

    assert length(first.events ++ second.events) == 6
    assert Enum.all?(second.events, &(&1.kind == :hold_acknowledged))

    assert {:error, {:invalid_params, %{"kind" => _}}} = events(c, %{"kind" => "nope"})
    assert {:error, {:invalid_params, %{"kind" => _}}} = events(c, %{"kind" => ""})
  end

  test "following the events cursor reads older events until none are left", c do
    {:ok, first} = events(c, %{"limit" => "25"})
    {:ok, second} = events(c, %{"limit" => "25", "cursor" => first.next_cursor})
    {:ok, third} = events(c, %{"limit" => "25", "cursor" => second.next_cursor})

    all = first.events ++ second.events ++ third.events
    assert length(all) == @events and length(Enum.uniq_by(all, & &1.id)) == @events
    assert third.next_cursor == nil
    # Each page is chronological and the pages walk back in time.
    assert Enum.map(all, & &1.at) |> Enum.sort({:asc, DateTime}) |> length() == @events
    assert List.last(second.events).at < hd(first.events).at
    assert hd(third.events).at == Enum.min_by(all, & &1.at, DateTime).at
  end

  test "a cursor is bound to its group, mission and list", c do
    {:ok, %{next_cursor: targets_cursor}} = targets(c, %{"limit" => "10"})
    {:ok, %{next_cursor: events_cursor}} = events(c, %{"limit" => "10"})
    other_group = %{c.group | command_group_id: "group-2"}
    other_mission = %{c.group | mission_id: "mission-2"}

    assert {:error, :invalid_cursor} =
             Page.targets(c.org, c.mission, other_group, %{"cursor" => targets_cursor})

    assert {:error, :invalid_cursor} =
             Page.targets(c.org, c.mission, other_mission, %{"cursor" => targets_cursor})

    assert {:error, :invalid_cursor} =
             Page.events(c.mission, other_group, %{"cursor" => events_cursor})

    assert {:error, :invalid_cursor} = targets(c, %{"cursor" => events_cursor})
    assert {:error, :invalid_cursor} = events(c, %{"cursor" => targets_cursor})
    assert {:error, :invalid_cursor} = targets(c, %{"cursor" => "not-a-cursor"})
    assert {:error, :invalid_cursor} = targets(c, %{"cursor" => 5})

    forged =
      Base.url_encode64(
        ~s({"m":"#{c.group.mission_id}","g":"#{c.group.command_group_id}","s":"targets","k":"x"}),
        padding: false
      )

    assert {:error, :invalid_cursor} = targets(c, %{"cursor" => forged})
  end

  test "bad limit, stage or q name the field", c do
    assert {:error, {:invalid_params, %{"limit" => _}}} = targets(c, %{"limit" => "0"})
    assert {:error, {:invalid_params, %{"limit" => _}}} = targets(c, %{"limit" => "501"})
    assert {:error, {:invalid_params, %{"limit" => _}}} = events(c, %{"limit" => "201"})
    assert {:error, {:invalid_params, %{"limit" => _}}} = events(c, %{"limit" => "x"})
    assert {:error, {:invalid_params, %{"stage" => _}}} = targets(c, %{"stage" => "nope"})

    assert {:error, {:invalid_params, %{"q" => _}}} =
             targets(c, %{"q" => String.duplicate("a", 101)})
  end

  test "the revision moves when anything a page of targets shows does, and not otherwise", c do
    same = Page.first(c.org, c.mission, c.group).targets_page.revision
    assert Page.first(c.org, c.mission, c.group).targets_page.revision == same

    # A member's stage.
    Stages.member!(c, c.group, 0, 1, %{attempt: {:released, :satisfied}, entry: :released})
    moved = Page.first(c.org, c.mission, c.group).targets_page.revision
    refute moved == same

    # Another member on a target, its stage unchanged.
    Stages.member!(c, c.group, 3, 1, %{lane: "lane-3", verifiers: []})
    refute Page.first(c.org, c.mission, c.group).targets_page.revision == moved
  end
end

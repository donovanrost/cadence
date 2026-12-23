defmodule Cadence.Telemetry.Alarms.EpisodeEventsTest do
  @moduledoc """
  QA-13201: an episode read carries the newest `Queries.events_shown/0` events, the total, the
  cursor of the page before them and the last escalation; `Queries.page_events/3` pages the rest
  by a keyset.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Telemetry.Alarms.{EpisodeEventRow, EpisodeRow, EventCursor, Queries}

  @mission "mission-episode-events"
  @org "org-episode-events"
  @at ~U[2026-11-14 07:00:00.000000Z]

  setup do
    persist_mission_scope(@org, @mission)

    Repo.insert!(%EpisodeRow{
      episode_id: "ep-1",
      organization_id: @org,
      mission_id: @mission,
      spacecraft_id: "sc-1",
      spacecraft_scope_id: "sc-1",
      source: "ground_limit",
      subject_key: "ep-1",
      parameter_ref: "HK.a",
      severity: "critical",
      peak_severity: "critical",
      source_state: "red",
      state: "active",
      opened_at: @at,
      last_observed_at: @at,
      last_evaluated_at: @at,
      opened_by_ref: "ref-1"
    })

    :ok
  end

  defp events!(specs) do
    specs
    |> Enum.with_index(1)
    |> Enum.each(fn {{kind, payload}, i} ->
      Repo.insert!(%EpisodeEventRow{
        event_id: "ev-#{String.pad_leading("#{i}", 5, "0")}",
        episode_id: "ep-1",
        organization_id: @org,
        mission_id: @mission,
        kind: kind,
        at: DateTime.add(@at, i),
        payload: payload
      })
    end)
  end

  defp notes(n), do: List.duplicate({"note", %{}}, n)

  test "a short history is whole: no older cursor, no escalation" do
    events!(notes(3))
    assert {:ok, episode} = Queries.get(@mission, "ep-1")
    assert length(episode.events) == 3
    assert %{events_total: 3, events_older: nil, last_escalation: nil} = episode
  end

  test "a long history is the newest K, oldest first, with the total and the older key" do
    k = Queries.events_shown()
    events!(notes(k + 25))
    assert {:ok, episode} = Queries.get(@mission, "ep-1")

    assert length(episode.events) == k
    assert hd(episode.events).id == "ev-#{String.pad_leading("#{26}", 5, "0")}"
    assert List.last(episode.events).id == "ev-#{String.pad_leading("#{k + 25}", 5, "0")}"
    assert episode.events_total == k + 25
    assert {_at, "ev-00026"} = episode.events_older
  end

  test "the last escalation and the acknowledgements around it come from the whole history" do
    k = Queries.events_shown()

    events!(
      [{"escalated", %{"to" => "caution"}}, {"acknowledged", %{}}] ++
        [{"escalated", %{"to" => "critical", "acknowledgement_cleared" => true}}] ++
        notes(k + 5)
    )

    assert {:ok, episode} = Queries.get(@mission, "ep-1")
    refute Enum.any?(episode.events, &(&1.kind == :escalated))

    assert %{
             id: "ev-00003",
             to: "critical",
             acknowledgement_cleared: true,
             acknowledged_before: true,
             acknowledged_after: false
           } = episode.last_escalation
  end

  test "pages walk back through the history with no gap and no repeat" do
    events!(notes(23))
    {:ok, first} = Queries.page_events(@mission, "ep-1", %{limit: 10})
    assert Enum.map(first.events, & &1.id) == for(i <- 14..23, do: id(i))

    {:ok, second} = Queries.page_events(@mission, "ep-1", %{limit: 10, before: first.next})
    assert Enum.map(second.events, & &1.id) == for(i <- 4..13, do: id(i))

    {:ok, third} = Queries.page_events(@mission, "ep-1", %{limit: 10, before: second.next})
    assert Enum.map(third.events, & &1.id) == for(i <- 1..3, do: id(i))
    assert third.next == nil
  end

  test "the page limit is 1 to 200 and an unknown episode is not found" do
    events!(notes(205))
    {:ok, big} = Queries.page_events(@mission, "ep-1", %{limit: 5_000})
    assert length(big.events) == 200
    {:ok, small} = Queries.page_events(@mission, "ep-1", %{limit: 0})
    assert length(small.events) == 1
    assert {:error, :episode_not_found} = Queries.page_events(@mission, "nope")
    assert {:error, :episode_not_found} = Queries.page_events("other-mission", "ep-1")
  end

  test "an events cursor round-trips and refuses anything else" do
    key = {@at, "ev-1"}
    assert {:ok, ^key} = key |> EventCursor.encode() |> EventCursor.decode()
    assert {:ok, nil} = EventCursor.decode(nil)
    assert {:error, :invalid_cursor} = EventCursor.decode("nonsense")

    assert {:error, :invalid_cursor} =
             EventCursor.decode(Base.url_encode64("[1]", padding: false))
  end

  defp id(i), do: "ev-#{String.pad_leading("#{i}", 5, "0")}"
end

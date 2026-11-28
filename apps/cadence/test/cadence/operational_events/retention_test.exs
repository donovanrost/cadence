defmodule Cadence.OperationalEvents.RetentionTest do
  @moduledoc """
  #771: `operational_events` is aged out by class of kind under the shared sweeper. A kind with no
  class is kept; a settled watermark event outlives the watermark history; replay-run events are not
  touched; the split of every kind is total.
  """
  use Cadence.DataCase, async: false

  alias Cadence.OperationalEvents.Event.Kind
  alias Cadence.OperationalEvents.Retention
  alias Cadence.Persistence.Retention, as: Settings
  alias Cadence.Persistence.Retention.Sweeper

  @now ~U[2026-11-28 12:00:00Z]

  setup do
    org = "org-events-#{Ecto.UUID.generate()}"
    first = "mission-events-a-#{Ecto.UUID.generate()}"
    second = "mission-events-b-#{Ecto.UUID.generate()}"
    persist_mission_scope(org, first)
    persist_mission_scope(org, second, mission_slug: second <> "-slug")
    %{org: org, first: first, second: second}
  end

  defp event!(c, mission, kind, days_old, opts \\ []) do
    id = "event-#{Ecto.UUID.generate()}"
    at = @now |> DateTime.add(-days_old * 86_400 + 60, :second) |> DateTime.to_naive()

    Repo.insert_all("operational_events", [
      %{
        event_id: id,
        organization_id: c.org,
        mission_id: mission,
        occurred_at: at,
        recorded_at: at,
        category: "telemetry",
        kind: Atom.to_string(kind),
        replay_run_id: Keyword.get(opts, :replay_run_id),
        inserted_at: at
      }
    ])

    id
  end

  defp present(ids) do
    Repo.all(from(e in "operational_events", where: e.event_id in ^ids, select: e.event_id))
    |> Enum.sort()
  end

  defp sweep(opts \\ []),
    do:
      Sweeper.sweep(
        Retention,
        Retention.initial_cursor(),
        [now: @now, chunk_rows: 1, pause_ms: 0] ++ opts
      )

  test "classes age out by their days; a kind with no class is kept however old", c do
    expired = [
      event!(c, c.first, :managed_timer_fired, 31),
      event!(c, c.second, :transport_event_handled, 45),
      event!(c, c.first, :source_watermark_advanced, 31),
      event!(c, c.first, :source_watermark_retreated, 40),
      event!(c, c.second, :operational_observable_metric_sampled, 33),
      event!(c, c.second, :operational_observable_state_changed, 33)
    ]

    young = [
      event!(c, c.first, :managed_timer_fired, 29),
      event!(c, c.first, :source_watermark_advanced, 1),
      event!(c, c.second, :operational_observable_metric_sampled, 0)
    ]

    kept = [
      event!(c, c.first, :dashboard_published, 400),
      event!(c, c.first, :activation_superseded, 400),
      event!(c, c.second, :realized_contact_interval, 400),
      event!(c, c.second, :source_health_degraded, 400),
      event!(c, c.first, :telemetry_observation_marked_conflict, 400)
    ]

    assert %{rows: 6, stopped: :done} = sweep()

    assert present(expired) == []
    assert present(young) == Enum.sort(young)
    assert present(kept) == Enum.sort(kept)
  end

  test "a settled watermark event outlives the watermark history, until its own days", c do
    settled_45 = event!(c, c.first, :source_watermark_settled, 45)
    settled_95 = event!(c, c.first, :source_watermark_settled, 95)
    advanced_45 = event!(c, c.first, :source_watermark_advanced, 45)

    assert %{rows: 2} = sweep()
    assert present([settled_45, settled_95, advanced_45]) == [settled_45]

    # A pass detail reads the latest settled event of its contact: still there at 45 days.
    assert %{rows: 0} = sweep(operational_event_settled_days: 100)
    assert present([settled_45]) == [settled_45]
  end

  test "events of a replay run are not touched", c do
    replayed = event!(c, c.first, :managed_timer_fired, 60, replay_run_id: "replay-run-1")
    assert %{rows: 0} = sweep()
    assert present([replayed]) == [replayed]
  end

  test "each class follows its own setting, defaulting from the ones that exist" do
    assert Settings.operational_event_days([], :settled) == 90
    assert Settings.operational_event_days([watermark_event_days: 12], :watermark) == 12

    assert Settings.operational_event_days(
             [operational_event_watermark_days: 5, watermark_event_days: 12],
             :watermark
           ) == 5

    assert Settings.operational_event_days([operational_event_runtime_days: 7], :runtime) == 7

    classes = Retention.classes([])
    assert Enum.map(classes, & &1.name) == [:runtime, :watermark, :settled, :observable]
  end

  test "chunks of one row walk the classes and end done" do
    assert {:more, 0, 1, _after} = chunk(0)
    assert {:more, 0, 2, _after} = chunk(1)
    assert {:more, 0, 3, _after} = chunk(2)
    assert {:done, 0, 3, _after} = chunk(3)
  end

  defp chunk(index) do
    {:ok, result} =
      Repo.transaction(fn ->
        Retention.sweep_chunk(index, @now, Keyword.put(Settings.settings(), :chunk_rows, 1))
      end)

    result
  end

  test "every kind is in a class or explicitly kept, never both" do
    classed = Retention.classes([]) |> Enum.flat_map(& &1.kinds)
    kept = Retention.kept_kinds()
    all = Enum.map(Kind.all(), &Atom.to_string/1)

    assert Enum.sort(classed ++ kept) == Enum.sort(all)
    assert classed -- Enum.uniq(classed) == []
    assert MapSet.disjoint?(MapSet.new(classed), MapSet.new(kept))
  end

  test "the sweep scans a class from the old end by the kind index" do
    %{rows: [[definition]]} =
      Repo.query!(
        "SELECT pg_get_indexdef('operational_events_kind_occurred_at_idx'::regclass)",
        []
      )

    assert definition =~ "(kind, occurred_at, event_id)"
  end
end

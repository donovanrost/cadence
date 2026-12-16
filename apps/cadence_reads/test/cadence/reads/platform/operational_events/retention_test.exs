defmodule Cadence.Platform.OperationalEvents.RetentionTest do
  @moduledoc """
  #771: `operational_events` is aged out by class of kind under the shared sweeper. A kind with no
  class is kept; a settled watermark event outlives the watermark history; replay-run events are not
  touched; the split of every kind is total.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Retention
  alias Cadence.Platform.Retention, as: Settings
  alias Cadence.Platform.Retention.Sweeper
  alias Cadence.Workspace.EventLog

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

    Repo.insert_all(
      "operational_events",
      [
        %{
          event_id: id,
          organization_id: c.org,
          mission_id: mission,
          occurred_at: at,
          recorded_at: at,
          category: "telemetry",
          kind: Atom.to_string(kind),
          replay_run_id: Keyword.get(opts, :replay_run_id),
          subject_kind: if(opts[:subject], do: "contact"),
          subject_id: opts[:subject],
          inserted_at: at
        }
      ],
      prefix: "platform"
    )

    id
  end

  defp present(ids) do
    Repo.all(
      from(e in "operational_events",
        prefix: "platform",
        where: e.event_id in ^ids,
        select: e.event_id
      )
    )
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
      event!(c, c.first, :managed_timer_fired, 32),
      event!(c, c.second, :transport_event_handled, 45),
      event!(c, c.first, :source_watermark_advanced, 32),
      event!(c, c.first, :source_watermark_retreated, 40),
      event!(c, c.second, :operational_observable_metric_sampled, 33),
      event!(c, c.second, :operational_observable_state_changed, 33),
      event!(c, c.first, :source_health_degraded, 91),
      event!(c, c.second, :source_capability_native, 32)
    ]

    young = [
      event!(c, c.first, :managed_timer_fired, 29),
      event!(c, c.first, :managed_timer_fired, 30),
      event!(c, c.first, :source_watermark_advanced, 1),
      event!(c, c.second, :operational_observable_metric_sampled, 0)
    ]

    kept = [
      event!(c, c.first, :dashboard_published, 400),
      event!(c, c.first, :activation_superseded, 400),
      event!(c, c.second, :realized_contact_interval, 400),
      event!(c, c.second, :source_binding_changed, 400),
      event!(c, c.first, :telemetry_observation_marked_conflict, 400)
    ]

    assert %{rows: 8, stopped: :done} = sweep()

    assert present(expired) == []
    assert present(young) == Enum.sort(young)
    assert present(kept) == Enum.sort(kept)
  end

  test "the default days of the high-volume classes cover the longest capped event read" do
    window = OperationalEvents.max_read_window_days()
    assert window == 31

    # Even where the observation retention is shorter, a default never ages a kind out inside it.
    short = [observation_days: 7, watermark_event_days: 7]

    for %{name: name, days: days} <- Retention.classes(short), name not in [:settled, :health] do
      assert days >= window, "#{name} keeps #{days} days, a capped read takes #{window}"
    end

    # An explicit setting is the operator's.
    assert [%{days: 5} | _] = Retention.classes(operational_event_runtime_days: 5)

    # The web's capped reads take exactly this window.
    assert EventLog.max_window_days() == window
  end

  test "a day inside the longest capped read is never aged out, by any default class", c do
    inside = [
      event!(c, c.first, :managed_timer_fired, 30),
      event!(c, c.first, :source_watermark_advanced, 30),
      event!(c, c.first, :operational_observable_metric_sampled, 30),
      event!(c, c.first, :source_capability_unknown, 30)
    ]

    assert %{rows: 0} = sweep(observation_days: 7, watermark_event_days: 7)
    assert present(inside) == Enum.sort(inside)
  end

  test "the newest settled watermark event of each contact has no age limit; superseded ones age out",
       c do
    old_newest = event!(c, c.first, :source_watermark_settled, 400, subject: "contact-a")
    older = event!(c, c.first, :source_watermark_settled, 500, subject: "contact-a")
    old_other = event!(c, c.first, :source_watermark_settled, 450, subject: "contact-b")
    young_superseded = event!(c, c.first, :source_watermark_settled, 20, subject: "contact-c")
    newer_c = event!(c, c.first, :source_watermark_settled, 10, subject: "contact-c")
    other_mission = event!(c, c.second, :source_watermark_settled, 450, subject: "contact-a")
    advanced = event!(c, c.first, :source_watermark_advanced, 45)

    assert %{rows: 2} = sweep()

    # contact-a's 500-day-old event was superseded by the 400-day-old one: gone. The newest of
    # every contact stays, however old; so does a superseded one inside the class days.
    assert present([
             old_newest,
             older,
             old_other,
             young_superseded,
             newer_c,
             other_mission,
             advanced
           ]) ==
             Enum.sort([old_newest, old_other, young_superseded, newer_c, other_mission])

    # A pass detail reads the newest one: still there.
    assert present([old_newest]) == [old_newest]
  end

  test "a settled event of another mission or a replay run does not supersede", c do
    lone = event!(c, c.first, :source_watermark_settled, 300, subject: "contact-a")
    _other = event!(c, c.second, :source_watermark_settled, 1, subject: "contact-a")

    _replayed =
      event!(c, c.first, :source_watermark_settled, 1,
        subject: "contact-a",
        replay_run_id: "replay-run-1"
      )

    assert %{rows: 0} = sweep()
    assert present([lone]) == [lone]
  end

  test "a superseded settled event waits for the class days, then goes", c do
    old = event!(c, c.first, :source_watermark_settled, 95, subject: "contact-a")
    _newer = event!(c, c.first, :source_watermark_settled, 94, subject: "contact-a")
    inside = event!(c, c.first, :source_watermark_settled, 60, subject: "contact-b")
    _newer_b = event!(c, c.first, :source_watermark_settled, 59, subject: "contact-b")

    assert %{rows: 1} = sweep()
    assert present([old, inside]) == [inside]

    # A longer class setting keeps it.
    again = event!(c, c.first, :source_watermark_settled, 95, subject: "contact-d")
    _newer_d = event!(c, c.first, :source_watermark_settled, 94, subject: "contact-d")
    assert %{rows: 0} = sweep(operational_event_settled_days: 100)
    assert present([again]) == [again]
  end

  test "events of a replay run are not touched", c do
    replayed = event!(c, c.first, :managed_timer_fired, 60, replay_run_id: "replay-run-1")
    assert %{rows: 0} = sweep()
    assert present([replayed]) == [replayed]
  end

  test "each class follows its own setting, defaulting from the ones that exist" do
    assert Settings.operational_event_days([], :settled) == 90
    assert Settings.operational_event_days([], :health) == 90

    assert Settings.operational_event_days([operational_event_capability_days: 9], :capability) ==
             9

    assert Settings.operational_event_days([], :runtime, 31) == 31
    assert Settings.operational_event_days([watermark_event_days: 12], :watermark) == 12

    assert Settings.operational_event_days(
             [operational_event_watermark_days: 5, watermark_event_days: 12],
             :watermark
           ) == 5

    assert Settings.operational_event_days([operational_event_runtime_days: 7], :runtime) == 7

    classes = Retention.classes([])

    assert Enum.map(classes, & &1.name) == [
             :runtime,
             :watermark,
             :settled,
             :health,
             :capability,
             :observable
           ]
  end

  test "chunks of one row walk the classes and end done" do
    assert {:more, 0, 1, _after} = chunk(0)
    assert {:more, 0, 2, _after} = chunk(1)
    assert {:more, 0, 3, _after} = chunk(2)
    assert {:more, 0, 4, _after} = chunk(3)
    assert {:more, 0, 5, _after} = chunk(4)
    assert {:done, 0, 5, _after} = chunk(5)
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
    all = Enum.map(OperationalEvents.registered_kinds(), &Atom.to_string/1)

    assert Enum.sort(classed ++ kept) == Enum.sort(all)
    assert classed -- Enum.uniq(classed) == []
    assert MapSet.disjoint?(MapSet.new(classed), MapSet.new(kept))
  end

  test "the sweep scans a class from the old end by the kind index" do
    %{rows: [[definition]]} =
      Repo.query!(
        "SELECT pg_get_indexdef('platform.operational_events_kind_occurred_at_idx'::regclass)",
        []
      )

    assert definition =~ "(kind, occurred_at, event_id)"

    %{rows: [[settled]]} =
      Repo.query!(
        "SELECT pg_get_indexdef('platform.operational_events_settled_subject_idx'::regclass)",
        []
      )

    assert settled =~ "source_watermark_settled"
    assert settled =~ "subject_id"
  end

  test "a chunk reads the old end of the kind index and never sorts the expired backlog" do
    Repo.query!(
      """
      INSERT INTO platform.operational_events (event_id, organization_id, mission_id, occurred_at, recorded_at,
                                      category, kind, subject_kind, subject_id, inserted_at)
      SELECT 'ev-' || g, 'org-explain', 'mission-explain',
             TIMESTAMP '2026-01-01' + (g || ' seconds')::interval,
             TIMESTAMP '2026-01-01' + (g || ' seconds')::interval,
             'telemetry', (ARRAY['managed_timer_fired', 'transport_event_handled', 'managed_timer_scheduled',
                                 'dashboard_published', 'source_watermark_settled',
                                 'source_watermark_advanced', 'source_health_degraded',
                                 'source_capability_native', 'operational_observable_state_changed',
                                 'operational_observable_metric_sampled'])[1 + g % 10],
             'contact', 'contact-' || (g % 50),
             TIMESTAMP '2026-01-01' + (g || ' seconds')::interval
      FROM generate_series(1, 20000) g
      """,
      []
    )

    Repo.query!("ANALYZE platform.operational_events", [])
    # The statement is the sweep's own; with sequential scans off, the plan shows which order the
    # index serves.
    Repo.query!("SET LOCAL enable_seqscan = off", [])
    cutoff = NaiveDateTime.new!(~D[2026-11-01], ~T[00:00:00])

    for class <- Retention.classes(Settings.settings()) do
      %{rows: rows} =
        Repo.query!("EXPLAIN " <> Retention.doomed_sql(class), [class.kinds, cutoff, 100])

      plan = Enum.map_join(rows, "\n", &hd/1)

      refute plan =~ ~r/\bSort\b/, "#{class.name} sorts its backlog:\n#{plan}"
      assert plan =~ "operational_events_kind_occurred_at_idx", "#{class.name}:\n#{plan}"
    end
  end
end

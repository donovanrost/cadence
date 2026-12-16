defmodule Cadence.Workspace.SourceTelemetry.PlanTest do
  @moduledoc """
  #698: one source's reads use the partial index on (organization, mission, subject, time), so one
  transport's read does not scan every observable event of the mission.
  """
  use Cadence.DataCase, async: false

  import Ecto.Query

  alias Cadence.Workspace.SourceTelemetry
  alias Cadence.Workspace.SourceTelemetry.History
  alias Ecto.Adapters.SQL

  @org "org-source-plan"
  @mission "mission-source-plan"
  @observable "comms.transport.connection_state"

  test "the index's two kinds are the reads' two kinds" do
    %{rows: [[definition]]} =
      Repo.query!(
        "SELECT pg_get_indexdef('platform.operational_events_source_subject_idx'::regclass)",
        []
      )

    for kind <- SourceTelemetry.event_kinds(), do: assert(definition =~ "'#{kind}'")
    assert definition =~ "replay_run_id IS NULL"
    assert definition =~ "subject_id, occurred_at DESC, event_id DESC"
  end

  test "a source's history and latest reads use the index, not a scan of the mission" do
    persist_mission_scope(@org, @mission)

    Repo.query!(
      """
      INSERT INTO platform.operational_events (event_id, organization_id, mission_id, occurred_at, recorded_at,
                                      category, kind, severity, subject_kind, subject_id, payload_document,
                                      source_record_kind, source_record_id, inserted_at)
      SELECT 'ev-' || g, $1, $2, TIMESTAMP '2026-11-20 00:00:00' + (g || ' seconds')::interval,
             TIMESTAMP '2026-11-20 00:00:00' + (g || ' seconds')::interval,
             'operational_observable', 'operational_observable_state_changed', 'info', 'transport',
             'tcp-' || (g % 8),
             jsonb_build_object('value', jsonb_build_object('observable_id', $3::text, 'connection_state', 'connected')),
             'connection_state_snapshot', 'snap-' || g,
             TIMESTAMP '2026-11-20 00:00:00' + (g || ' seconds')::interval
      FROM generate_series(1, 20000) g
      """,
      [@org, @mission, @observable]
    )

    # BUG-ORCH-1. The reads filter on the payload's observable id; without statistics on that
    # expression the planner guesses 0.5% selectivity, estimates 2 rows for a 1001-row history
    # page, and then a plain subject index plus a sort costs about the same as the partial index
    # (the dead pages rolled-back tests leave decide it). With them it knows the source's
    # ~2500 events exceed the page, so reading the ordered partial index and stopping early wins
    # by a wide margin on any database. Both are transactional, like the fixture.
    Repo.query!(
      """
      CREATE STATISTICS source_plan_observable_stats
        ON ((payload_document -> 'value') ->> 'observable_id')
        FROM platform.operational_events
      """,
      []
    )

    Repo.query!("ANALYZE platform.operational_events", [])
    Repo.query!("SET LOCAL enable_seqscan = off", [])

    from_t = ~U[2026-11-20 00:00:00Z]
    to_t = ~U[2026-11-21 00:00:00Z]

    history =
      @org
      |> History.events(@mission, "transport", "tcp-7", @observable)
      |> SourceTelemetry.within(from_t, to_t)
      |> order_by([e], desc: e.occurred_at, desc: e.event_id)
      |> limit(1001)
      |> select([e], e.event_id)

    latest =
      @org
      |> SourceTelemetry.scoped(@mission)
      |> where([e], e.subject_kind == "transport" and e.subject_id == "tcp-7")
      |> SourceTelemetry.within(from_t, to_t)
      |> order_by([e], desc: e.occurred_at, desc: e.event_id)
      |> limit(1)
      |> select([e], e.event_id)

    for {name, query} <- [history: history, latest: latest] do
      plan = SQL.explain(Repo, :all, query)

      assert plan =~ "operational_events_source_subject_idx", "#{name}:\n#{plan}"
      refute plan =~ ~r/\bSort\b/, "#{name} sorts:\n#{plan}"
    end
  end
end

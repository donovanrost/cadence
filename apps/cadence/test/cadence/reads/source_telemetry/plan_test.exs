defmodule Cadence.Reads.SourceTelemetry.PlanTest do
  @moduledoc """
  #698: one source's reads use the partial index on (organization, mission, subject, time), so one
  transport's read does not scan every observable event of the mission.
  """
  use Cadence.DataCase, async: false

  import Ecto.Query

  alias Cadence.Reads.SourceTelemetry
  alias Cadence.Reads.SourceTelemetry.History
  alias Ecto.Adapters.SQL

  @org "org-source-plan"
  @mission "mission-source-plan"
  @observable "comms.transport.connection_state"

  test "the index's two kinds are the reads' two kinds" do
    %{rows: [[definition]]} =
      Repo.query!("SELECT pg_get_indexdef('operational_events_source_subject_idx'::regclass)", [])

    for kind <- SourceTelemetry.event_kinds(), do: assert(definition =~ "'#{kind}'")
    assert definition =~ "replay_run_id IS NULL"
    assert definition =~ "subject_id, occurred_at DESC, event_id DESC"
  end

  # One busy source (80% of the rows) among forty: its newest page must come off the ordered index,
  # not from sorting the source's whole window.
  test "a source's history and latest reads use the index, not a scan of the mission" do
    persist_mission_scope(@org, @mission)

    Repo.query!(
      """
      INSERT INTO operational_events (event_id, organization_id, mission_id, occurred_at, recorded_at,
                                      category, kind, severity, subject_kind, subject_id, payload_document,
                                      source_record_kind, source_record_id, inserted_at)
      SELECT 'ev-' || g, $1, $2, TIMESTAMP '2026-11-20 00:00:00' + (g || ' seconds')::interval,
             TIMESTAMP '2026-11-20 00:00:00' + (g || ' seconds')::interval,
             'operational_observable', 'operational_observable_state_changed', 'info', 'transport',
             CASE WHEN g % 10 < 8 THEN 'tcp-7' ELSE 'tcp-' || (g % 40) END,
             jsonb_build_object('value', jsonb_build_object('observable_id', $3::text, 'connection_state', 'connected')),
             'connection_state_snapshot', 'snap-' || g,
             TIMESTAMP '2026-11-20 00:00:00' + (g || ' seconds')::interval
      FROM generate_series(1, 20000) g
      """,
      [@org, @mission, @observable]
    )

    Repo.query!("ANALYZE operational_events", [])
    Repo.query!("SET LOCAL enable_seqscan = off", [])

    # The older (org, mission, subject) index also matches these queries, and which one the planner
    # prefers is a matter of its estimates. What this test pins is that the partial index *applies*
    # (its predicate is provable from the query) and serves the newest-first order: with sorting made
    # prohibitive, the only way to avoid a Sort is the ordered index.
    Repo.query!("SET LOCAL enable_sort = off", [])
    Repo.query!("SET LOCAL enable_bitmapscan = off", [])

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

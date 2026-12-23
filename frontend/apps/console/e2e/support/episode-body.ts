type Json = Record<string, unknown>;

/**
 * An episode's detail as the server sends it (`src/features/alarms/api/episodes.ts`: the events held,
 * their total, the cursor of the page before them, the last escalation). The detail reader is strict,
 * so a field the server added and this fixture lacks makes the screen drop the whole episode (R132
 * did, and the lifecycle specs lost their Acknowledge button); `episode-body.test.ts` decodes it.
 */
export function detailBody(episode: Json, events: readonly Json[]): Json {
  return {
    ...episode,
    events,
    events_total: events.length,
    events_older_cursor: null,
    last_escalation: null,
  };
}

export function lifecycleEpisode(): Json {
  const opened = "2026-11-08T22:55:20Z";
  return {
    id: "alarm_episode_qa_1",
    source: "ground_limit",
    status: "new",
    cleared_unacknowledged: false,
    severity: "critical",
    peak_severity: "critical",
    source_state: "red_low",
    spacecraft_id: "spacecraft-earendil-001",
    spacecraft: {
      id: "spacecraft-earendil-001",
      name: "EARENDIL-001",
      scid: 1,
      plane: null,
      in_contact: null,
      next_aos_at: null,
    },
    point: { id: "EPS.sa1_current", name: "sa1_current", unit: "A" },
    thresholds: { red_low: -5.5, yellow_low: -5, yellow_high: 5, red_high: 6 },
    context: {
      limit_set_name: "DEFAULT",
      limit_definition_id: "limit_qa",
      limit_definition_version: 1,
    },
    opened_at: opened,
    cleared_at: null,
    first_value: -5.8,
    last_value: -6.1,
    last_observed_at: "2026-11-08T22:55:57Z",
    last_evaluated_at: new Date(Date.now() - 120_000).toISOString(),
    acknowledged_at: null,
    acknowledged_by: null,
    assignee: null,
    assigned_at: null,
  };
}

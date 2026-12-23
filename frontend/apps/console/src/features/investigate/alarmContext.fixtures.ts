/** Wire bodies of the alarm context and the reads it stands in for (raw JSON, as the server sends). */

export const POINT = "EPS.VBAT";
const FROM = "2026-12-20T00:00:00Z";
const TO = "2026-12-20T06:00:00Z";

export const alarmRow = {
  id: "tr-1",
  spacecraft_id: "sc-204",
  point: { id: POINT, name: "VBAT", subsystem: "EPS", unit: "V", description: null },
  severity: "critical",
  active: true,
  first_crossed_at: "2026-12-20T05:40:00Z",
  generation_time: "2026-12-20T05:40:00Z",
  received_at: "2026-12-20T05:40:01Z",
};

const craft = {
  id: "sc-204",
  name: "EARENDIL-204",
  scid: 204,
  plane: 3,
  in_contact: null,
  next_aos_at: null,
};

export const episodeBody = (over: Record<string, unknown> = {}) => ({
  id: "ep-1",
  source: "ground_limit",
  status: "new",
  cleared_unacknowledged: false,
  severity: "critical",
  peak_severity: "critical",
  source_state: "red_low",
  spacecraft_id: "sc-204",
  spacecraft: craft,
  point: { id: POINT, name: "VBAT", unit: "V" },
  thresholds: { red_low: 24, yellow_low: 25, yellow_high: 33, red_high: 34 },
  opened_at: "2026-12-20T05:40:00Z",
  cleared_at: null,
  first_value: 23.4,
  last_value: 23.1,
  last_observed_at: "2026-12-20T05:45:00Z",
  last_evaluated_at: "2026-12-20T05:45:00Z",
  acknowledged_at: null,
  acknowledged_by: null,
  assignee: null,
  assigned_at: null,
  ...over,
});
export const episodeDetailBody = (over: Record<string, unknown> = {}) => ({
  ...episodeBody(over),
  events: [],
  events_total: 0,
  events_older_cursor: null,
  last_escalation: null,
});
export const clearedBody = () => episodeBody({ id: "ep-0", status: "cleared", cleared_at: TO });

export const historyBody = {
  point_id: POINT,
  unit: "V",
  description: null,
  spacecraft_id: "sc-204",
  from: FROM,
  to: TO,
  bucket_width_ms: 60_000,
  truncated: false,
  resolution: "raw",
  buckets: [
    { t: FROM, t_end: "2026-12-20T00:01:00Z", min: 23, max: 25, last: 24, mean: 24, count: 3 },
  ],
};

export const intervalsBody = {
  point_id: POINT,
  spacecraft_id: "sc-204",
  from: FROM,
  to: TO,
  intervals: [],
  truncated: false,
};

export const alarmContextBody = (over: Record<string, unknown> = {}) => ({
  spacecraft_id: "sc-204",
  alarm: alarmRow,
  point: { id: POINT, name: "VBAT", unit: "V" },
  episode: episodeDetailBody(),
  resolved: null,
  trend: { history: historyBody, intervals: intervalsBody, unavailable: [] },
  sisters: null,
  ...over,
});

export const occurrenceBody = {
  id: "ep-1",
  source: "ground_limit",
  status: "new",
  severity: "critical",
  peak_severity: "critical",
  condition: "red_low",
  direction: "low",
  point: { id: POINT, name: "VBAT", unit: "V" },
  opened_at: "2026-12-20T05:40:00Z",
  cleared_at: null,
  duration_s: null,
  ended: null,
  cleared_unacknowledged: false,
  acknowledged_by: null,
  first_value: 23.4,
  last_value: 23.1,
};

export const episodeListBody = {
  counts: { d7: 1, d30: 1, d90: 1 },
  retention_days: null,
  items: [occurrenceBody],
  next_before: null,
};

export const episodeHistoryBody = {
  counts: { d7: 1, d30: 1, d90: 1 },
  median_duration_s: null,
  first_opened_at: "2026-12-20T05:40:00Z",
  retention_days: null,
  items: [],
  next_before: null,
};

export const episodeContextBody = (over: Record<string, unknown> = {}) => ({
  spacecraft_id: "sc-204",
  episode_id: "ep-1",
  window: { from: FROM, to: TO },
  trend: { history: historyBody, intervals: intervalsBody, unavailable: [] },
  occurrences: episodeHistoryBody,
  ...over,
});

/** `GET /alarm-episodes` (the list): the open episodes given, each a list-shaped episode. */
export const episodesListBody = (...ids: string[]) => ({
  summary: { active: ids.length },
  permissions: ["alarm.acknowledge"],
  episodes: ids.map((id) => episodeBody({ id })),
});

export const alarmsBody = (...rows: unknown[]) => ({
  observed_at: "2026-12-20T06:00:00Z",
  summary: { active: rows.length, critical: rows.length, caution: 0, latest_transition_at: null },
  total: rows.length,
  alarms: rows,
});

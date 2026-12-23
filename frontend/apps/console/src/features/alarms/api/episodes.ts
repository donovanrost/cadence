import {
  actor as sharedActor,
  decoders as d,
  spacecraftId as spacecraftIdReader,
  scid as scidReader,
  spacecraftRef,
  pointId as pointIdReader,
  type Decoded,
  type MissionId,
  type ApiResult,
  request,
  requestPage,
  type ApiError,
} from "@/api/index.ts";
import { sourceStates, thresholdsReader, engineeringValue } from "./alarms.ts";

/** Contract: docs/apogee/api/alarms-console.md (alarm episodes, DECISIONS #6/#17/#22). */

/** The shared entity (typing §12 A5). */
const actor = sharedActor;

/**
 * The craft an episode is on (QA-5003): identity, plane, and the contact facts the Next contact
 * column shows. `in_contact` and `next_aos_at` are null when the mission tracks no reservations.
 */
export const episodeSpacecraft = d.object({
  id: spacecraftIdReader,
  name: d.nullable(d.string),
  scid: d.nullable(scidReader),
  plane: d.nullable(d.integer),
  in_contact: d.nullable(d.boolean),
  next_aos_at: d.nullable(d.timestamp),
});
export type EpisodeSpacecraft = Decoded<typeof episodeSpacecraft>;

const episodeFields = {
  id: d.token,
  source: d.oneOf(["catalog_monitoring", "ground_limit"] as const),
  status: d.oneOf(["new", "acknowledged", "cleared"] as const),
  cleared_unacknowledged: d.boolean,
  severity: d.oneOf(["critical", "caution"] as const),
  peak_severity: d.oneOf(["critical", "caution"] as const),
  source_state: d.nullable(d.known(sourceStates)),
  spacecraft_id: d.nullable(spacecraftIdReader),
  spacecraft: d.nullable(episodeSpacecraft),
  point: d.object({ id: pointIdReader, name: d.string, unit: d.nullable(d.string) }),
  thresholds: d.nullable(thresholdsReader),
  opened_at: d.timestamp,
  cleared_at: d.nullable(d.timestamp),
  first_value: d.nullable(engineeringValue),
  last_value: d.nullable(engineeringValue),
  last_observed_at: d.nullable(d.timestamp),
  last_evaluated_at: d.nullable(d.timestamp),
  acknowledged_at: d.nullable(d.timestamp),
  acknowledged_by: d.nullable(actor),
  assignee: d.nullable(sharedActor),
  assigned_at: d.nullable(d.timestamp),
  /** U68 R5 (api 0619ac94a): the ground-limit definition that opened it; null for catalog. */
  limit_definition_id: d.optional(d.nullable(d.token)),
  limit_definition_version: d.optional(d.nullable(d.integer)),
  limit_set_name: d.optional(d.nullable(d.string)),
  /** The sample that opened it (catalog monitoring: no sample, at = opened_at). */
  trigger: d.optional(
    d.nullable(
      d.object({
        sample_id: d.nullable(d.token),
        sample_type: d.nullable(
          d.knownText(["telemetry_sample", "derived_telemetry_sample"] as const),
        ),
        point_id: pointIdReader,
        at: d.timestamp,
        /** api D1 part A: the receipt time the one-sample read matches on; null without a sample. */
        receipt_time: d.optional(d.nullable(d.timestamp)),
      }),
    ),
  ),
} as const;

export const episode = d.object(episodeFields);

/**
 * An episode's event kinds (alarms-console.md). Read with knownText (rule 3), so a kind this console
 * doesn't know reads as a neutral line with the server's word, never failing the whole episode.
 */
export const episodeEventKinds = [
  "raised",
  "escalated",
  "deescalated",
  "acknowledged",
  "assigned",
  "unassigned",
  "note",
  "handed_off",
  "cleared",
  // #451 (#1072): the rules in force on the alarm's parameter changed while it was open.
  "rule_changed",
] as const;

export const episodeEventReader = d.object({
  id: d.token,
  kind: d.knownText(episodeEventKinds),
  actor: d.nullable(actor),
  at: d.timestamp,
  /** U68 R5: the sample a source record's event was caused by; null for people's actions. */
  sample: d.optional(
    d.nullable(
      d.object({
        id: d.nullable(d.token),
        at: d.timestamp,
        receipt_time: d.optional(d.nullable(d.timestamp)),
      }),
    ),
  ),
  // Kind-specific; read per kind in episodeEventText, never trusted as a whole.
  payload: (value: unknown) => (value !== null && typeof value === "object" ? value : {}),
});

/**
 * QA-13201: how many of an episode's newest events a detail carries
 * (`Cadence.Telemetry.Alarms.Queries` `@events_shown`). Older ones come from `fetchEpisodeEvents`.
 */
export const EPISODE_EVENTS_SHOWN = 100;

/**
 * The newest escalation of the whole history, found by the server (a detail holds only the newest
 * events, so the console cannot find it among them): `to` the severity it went to,
 * `acknowledgement_cleared` the event's own flag (null when it says none), and whether anyone
 * acknowledged before and after it.
 */
export const lastEscalationReader = d.object({
  id: d.token,
  at: d.timestamp,
  to: d.nullable(d.string),
  acknowledgement_cleared: d.nullable(d.boolean),
  acknowledged_before: d.boolean,
  acknowledged_after: d.boolean,
});

export const episodeDetail = d.object({
  ...episodeFields,
  // bound: the newest 100 events (apps/cadence_telemetry/lib/cadence/telemetry/alarms/queries.ex `@events_shown`)
  events: d.array(episodeEventReader, EPISODE_EVENTS_SHOWN),
  /** Every event the episode has, held here or not. */
  events_total: d.integer,
  /** The cursor of the page before the oldest event held; null when the history is whole. */
  events_older_cursor: d.nullable(d.token),
  last_escalation: d.nullable(lastEscalationReader),
});

export type EpisodeDetail = Decoded<typeof episodeDetail>;

const eventsPage = d.object({
  // bound: limit 1..200 (apps/cadence_web/lib/cadence_web/console/telemetry/alarm_episode_controller.ex `limit/1`)
  events: d.array(episodeEventReader, 200),
});

export const episodesReader = d.object({
  summary: d.object({
    active: d.integer,
    /** U69 A6 (api 7c79147e7): the mission's newest state change; optional until it ships. */
    latest_change: d.optional(
      d.nullable(
        d.object({
          at: d.timestamp,
          kind: d.knownText(["raised", "escalated", "deescalated", "cleared"] as const),
          spacecraft_id: d.nullable(d.token),
          episode_id: d.token,
          /** The craft's name and SCID, so the header line needs no fleet read. */
          spacecraft: d.optional(d.nullable(spacecraftRef)),
        }),
      ),
    ),
  }),
  // bound: fixed list: permission words the server grants (the viewer's own), a closed vocabulary
  permissions: d.array(d.token, 20),
  // bound: limit 1..200 (apps/cadence_web/lib/cadence_web/console/telemetry/alarm_episode_controller.ex:127,157)
  episodes: d.array(episode, 200),
});

export type Episodes = Decoded<typeof episodesReader>;

const base = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/alarm-episodes`;

export function fetchEpisodes(
  missionId: MissionId,
  query: Readonly<{
    spacecraftId?: string;
    state?: "active" | "cleared" | "all";
    /** Rows wanted, newest first (the server's order); 200 when omitted. */
    limit?: number;
  }>,
  signal?: AbortSignal,
): Promise<ApiResult<Episodes>> {
  const params = new URLSearchParams({
    state: query.state ?? "active",
    limit: String(query.limit ?? 200),
  });
  if (query.spacecraftId) params.set("spacecraft_id", query.spacecraftId);
  return request(
    `${base(missionId)}?${params.toString()}`,
    episodesReader,
    signal ? { signal } : {},
  );
}

/** A6d (api 23c06033f): one page of episodes in the server's order, with its next cursor. */
export function fetchEpisodePage(
  missionId: MissionId,
  state: "active" | "cleared",
  cursor: string | null,
  signal?: AbortSignal,
) {
  const params = new URLSearchParams({ state, limit: "200" });
  if (cursor) params.set("cursor", cursor);
  return requestPage(
    `${base(missionId)}?${params.toString()}`,
    episodesReader,
    signal ? { signal } : {},
  );
}

export function fetchEpisode(missionId: MissionId, episodeId: string, signal?: AbortSignal) {
  return request(
    `${base(missionId)}/${encodeURIComponent(episodeId)}`,
    episodeDetail,
    signal ? { signal } : {},
  );
}

/**
 * QA-13201: a page of the events before `cursor` (an episode detail's `events_older_cursor`, or a
 * previous page's), oldest first, with the cursor of the page before it (null at the start).
 */
export function fetchEpisodeEvents(
  missionId: MissionId,
  episodeId: string,
  cursor: string,
  signal?: AbortSignal,
) {
  const params = new URLSearchParams({ limit: "200", cursor });
  return requestPage(
    `${base(missionId)}/${encodeURIComponent(episodeId)}/events?${params.toString()}`,
    eventsPage,
    signal ? { signal } : {},
  );
}

export type EpisodeCommand =
  | Readonly<{ kind: "acknowledge"; note?: string }>
  | Readonly<{ kind: "assign"; userId: string | null; note?: string }>
  | Readonly<{ kind: "hand_off"; to: string | null; note: string }>
  | Readonly<{ kind: "note"; note: string }>;

/**
 * Write outcome (ux U20): `rejected` = the server refused and nothing changed; `unclear` = no
 * readable answer (network, 5xx, malformed), so the change may or may not have happened.
 */
export type CommandOutcome =
  | Readonly<{ status: "done"; episode: EpisodeDetail }>
  | Readonly<{ status: "rejected"; error: ApiError }>
  | Readonly<{ status: "unclear"; error: ApiError }>;

function bodyOf(command: EpisodeCommand): { path: string; body: Record<string, unknown> } {
  const note = "note" in command && command.note?.trim() ? { note: command.note.trim() } : {};
  switch (command.kind) {
    case "acknowledge":
      return { path: "acknowledge", body: note };
    case "assign":
      return { path: "assign", body: { user_id: command.userId, ...note } };
    case "hand_off":
      return { path: "hand-off", body: { to: command.to, note: command.note } };
    case "note":
      return { path: "notes", body: { note: command.note } };
  }
}

export async function runEpisodeCommand(
  missionId: MissionId,
  episodeId: string,
  command: EpisodeCommand,
): Promise<CommandOutcome> {
  const { path, body } = bodyOf(command);
  const result = await request(
    `${base(missionId)}/${encodeURIComponent(episodeId)}/${path}`,
    episodeDetail,
    {
      method: "POST",
      body,
    },
  );
  if (result.ok) return { status: "done", episode: result.value };
  const e = result.error;
  const rejected =
    e.kind === "forbidden" ||
    e.kind === "not_found" ||
    e.kind === "conflict" ||
    e.kind === "invalid" ||
    e.kind === "unauthenticated";
  return rejected ? { status: "rejected", error: e } : { status: "unclear", error: e };
}

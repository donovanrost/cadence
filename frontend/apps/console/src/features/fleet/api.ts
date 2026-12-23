import type { MissionId, Scid, SpacecraftId } from "@/api/index.ts";
import {
  spacecraftId as spacecraftIdReader,
  scid as scidReader,
  decoders as d,
  request,
  requestPage,
  type ApiResult,
  type Decoded,
  pointId as pointIdReader,
} from "@/api/index.ts";

/** Contract: docs/apogee/api/ops.md, `GET /api/v1/missions/:mission_id/fleet`. */

export const fleetStates = ["critical", "caution", "stale", "nominal", "never_heard"] as const;
export type FleetState = (typeof fleetStates)[number];

const limitState = d.oneOf(["critical", "caution", "nominal", "no_data"] as const);
/** The evaluator's own state (Cadence.Limits.Evaluator), before normalising to limit_state. */
export const rawLimitStates = [
  "green",
  "yellow_low",
  "yellow_high",
  "red_low",
  "red_high",
  "blue",
] as const;
export type RawLimitState = (typeof rawLimitStates)[number];

const worstPoint = d.object({
  point_id: pointIdReader,
  point_name: d.string,
  // Exact server value: numbers stay numbers, enum/text values stay text.
  value: d.nullable((value, path) => (typeof value === "string" ? value : d.number(value, path))),
  limit_state: limitState,
  raw_limit_state: d.nullable(d.known(rawLimitStates)),
  received_at: d.nullable(d.timestamp),
  /**
   * #926: a live alarm (catalog_monitoring: value and raw_limit_state are null) or a ground-limit
   * result; a source this console doesn't know reads "unrecognized" and claims neither (#927).
   */
  source: d.known(["catalog_monitoring", "ground_limit"] as const),
  /** When the ground-limit evaluation ran (not when its sample arrived); null for a live alarm. */
  evaluated_at: d.nullable(d.timestamp),
});

const profile = d.object({
  id: d.token,
  name: d.nullable(d.string),
  version: d.nullable(d.integer),
});

const spacecraft = d.object({
  id: spacecraftIdReader,
  name: d.string,
  scid: scidReader,
  profile: d.nullable(profile),
  plane: d.nullable(d.integer),
  slot: d.nullable(d.integer),
  phase_deg: d.nullable(d.number),
  // free-text: spacecraft metadata an operator sets (FleetStatus reads it as any string).
  operational_phase: d.nullable(d.token),
  state: d.oneOf(fleetStates),
  limit_state: limitState,
  violating_points: d.integer,
  worst_point: d.nullable(worstPoint),
  last_received_at: d.nullable(d.timestamp),
  stale: d.boolean,
  in_contact: d.nullable(d.boolean),
  /** Planned times from booked reservations (M7); null = not tracked / none booked. */
  next_aos_at: d.nullable(d.timestamp),
  last_los_at: d.nullable(d.timestamp),
});

const count = d.integer;

const counts = d.object({
  total: count,
  critical: count,
  caution: count,
  stale: count,
  nominal: count,
  never_heard: count,
  fresh: count,
  in_contact: d.nullable(count),
  passes_next_2h: d.nullable(count),
  critical_delta_1h: d.nullable(d.integer),
});

/** The counts of the rows a filter keeps (R66): the state partition, fresh and in contact (null: not tracked). */
const matchedCountsShape = d.object({
  total: count,
  critical: count,
  caution: count,
  stale: count,
  nominal: count,
  never_heard: count,
  fresh: count,
  in_contact: d.nullable(count),
});
export type MatchedCounts = Decoded<typeof matchedCountsShape>;

const commands = d.object({
  queued: count,
  in_flight: count,
  failed: count,
  approval_pending: count,
  awaiting_viewer: count,
});

/** The mission's envelope on `GET /fleet` and on the `fleet` push (live.ts): no rows. */
export const fleetEnvelope = {
  observed_at: d.timestamp,
  stale_after_s: d.integer,
  last_received_at: d.nullable(d.timestamp),
  counts,
  commands,
  limits: d.object({ configured: d.boolean }),
  /** The planes the fleet flies, ascending (R50a). */
  planes: d.cut(d.integer, 10_000, "Fleet planes"),
  /** 17deb3c1: 'degraded' when the TSDB lookup timed out (live values and limits only). */
  telemetry: d.optional(d.oneOf(["ok", "degraded"] as const)),
} as const;

/** The worst point a layout row names (R66): enough for a hover, `worstPointLabel`'s words. */
const layoutWorstPoint = d.object({
  point_name: d.string,
  source: d.known(["catalog_monitoring", "ground_limit"] as const),
  evaluated_at: d.nullable(d.timestamp),
});

/**
 * `GET /fleet/layout`'s row, and the push's: what the matrix and the constellation place, what the
 * profile filter dims by and what a hover says (R66: profile, last heard, worst point).
 */
export const layoutRow = d.object({
  id: spacecraftIdReader,
  scid: scidReader,
  name: d.string,
  plane: d.nullable(d.integer),
  slot: d.nullable(d.integer),
  phase_deg: d.nullable(d.number),
  state: d.oneOf(fleetStates),
  in_contact: d.nullable(d.boolean),
  profile_id: d.nullable(d.token),
  last_received_at: d.nullable(d.timestamp),
  worst_point: d.nullable(layoutWorstPoint),
});
export type FleetLayoutRow = Decoded<typeof layoutRow>;
/** What placing a spacecraft in the matrix or the constellation needs: a layout row, or a full row. */
export type PlacedRow = Pick<
  FleetLayoutRow,
  "id" | "scid" | "name" | "plane" | "slot" | "phase_deg" | "state" | "in_contact"
>;

/** What the target matrix places: a name, an SCID, a plane and a slot (a layout row, a full row, or a target). */
export type Placeable = Pick<PlacedRow, "scid" | "name" | "plane" | "slot"> & { id: string };

/** One page of `GET /fleet` (R50a): the envelope, `matched` (what the filters keep) and at most 200 rows, worst first. */
const fleetPageShape = d.object({
  ...fleetEnvelope,
  matched: d.integer,
  matched_counts: matchedCountsShape,
  // bound: a page, `limit` 1..200 (apps/cadence_web/lib/cadence_web/console/fleet/fleet_params.ex:11)
  spacecraft: d.array(spacecraft, 200),
});

/** `GET /fleet/layout`: one compact row per spacecraft, the whole fleet in one read (Fleet and Now only). */
export const fleetLayoutReader = d.object({
  observed_at: d.timestamp,
  // The whole fleet by design (Fleet and Now only); past 20,000 the rest is left out and counted.
  rows: d.cut(layoutRow, 20_000, "Fleet layout"),
});
export type FleetLayout = Decoded<typeof fleetLayoutReader>;

type Page = Decoded<typeof fleetPageShape>;
/** True when the state counts add up to the total (the invariant the envelope must keep). */
export function countsPartition(counts: Page["counts"]): boolean {
  return (
    counts.critical + counts.caution + counts.stale + counts.nominal + counts.never_heard ===
    counts.total
  );
}

/** The envelope and the rows a screen shows: one worst-first page (or the pages loaded so far). */
export type Fleet = Omit<Page, "matched" | "matched_counts">;
/** What one read of `GET /fleet` answers: the rows plus how many match and where the next page starts. */
export type FleetPage = Fleet &
  Readonly<{
    matched: number;
    /** The counts of those rows (the stat strip of a filtered Fleet). */
    matchedCounts: MatchedCounts;
    nextCursor: string | null;
  }>;
export type FleetEnvelope = Omit<Fleet, "spacecraft">;
export type FleetSpacecraft = Fleet["spacecraft"][number];
export type FleetWorstPoint = NonNullable<FleetSpacecraft["worst_point"]>;

/** A fleet read that hasn't answered by now is reported, not waited on (qa: a hung TSDB held it 2 min). */
export const FLEET_TIMEOUT_MS = 20_000;
/** The rows a page asks for when the screen names no size. */
export const FLEET_PAGE_SIZE = 50;

/** What `GET /fleet` filters by (the server's, R50a). */
export type FleetQuery = Readonly<{
  states?: readonly FleetState[];
  plane?: number | null;
  /** The plane of this spacecraft (`scid:<n>` or an id): the server reads it, so no row is needed first. */
  planeOf?: string;
  profile?: string | null;
  q?: string;
  /** In contact now (`in_contact` true). */
  contact?: boolean;
  ids?: readonly string[];
}>;

function fleetParams(query: FleetQuery, page?: Readonly<{ limit: number; cursor: string | null }>) {
  const params = new URLSearchParams();
  if (page !== undefined) {
    params.set("limit", String(page.limit));
    if (page.cursor !== null) params.set("cursor", page.cursor);
  }
  if (query.states !== undefined && query.states.length > 0)
    params.set("state", query.states.join(","));
  if (query.plane != null) params.set("plane", String(query.plane));
  if (query.planeOf) params.set("plane_of", query.planeOf);
  if (query.profile) params.set("profile", query.profile);
  if (query.q) params.set("q", query.q);
  if (query.contact === true) params.set("contact", "1");
  if (query.ids !== undefined && query.ids.length > 0) params.set("ids", query.ids.join(","));
  return params.toString();
}

const fleetPath = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/fleet`;

/** `GET /fleet`: one worst-first page; `cursor` is the previous page's `nextCursor`. */
export async function fetchFleetPage(
  missionId: MissionId,
  query: FleetQuery,
  options: Readonly<{ limit?: number; cursor?: string | null; signal?: AbortSignal }> = {},
): Promise<ApiResult<FleetPage>> {
  const params = fleetParams(query, {
    limit: options.limit ?? FLEET_PAGE_SIZE,
    cursor: options.cursor ?? null,
  });
  const page = await requestPage(`${fleetPath(missionId)}?${params}`, fleetPageShape, {
    timeoutMs: FLEET_TIMEOUT_MS,
    ...(options.signal ? { signal: options.signal } : {}),
  });
  if (!page.ok) return page;
  const { matched, matched_counts: matchedCounts, ...fleet } = page.value.value;
  return countsPartition(fleet.counts)
    ? { ok: true, value: { ...fleet, matched, matchedCounts, nextCursor: page.value.nextCursor } }
    : { ok: false, error: { kind: "malformed", message: "counts that add up to the total" } };
}

/** `GET /fleet/layout`: the whole fleet as compact rows, for the matrix and the constellation. */
export function fetchFleetLayout(
  missionId: MissionId,
  signal?: AbortSignal,
): Promise<ApiResult<FleetLayout>> {
  return request(`${fleetPath(missionId)}/layout`, fleetLayoutReader, {
    timeoutMs: FLEET_TIMEOUT_MS,
    ...(signal ? { signal } : {}),
  });
}

/** A neighbour in the plane (or the fleet): enough to link to it and to label it. */
const neighbour = d.object({ id: spacecraftIdReader, scid: scidReader, name: d.string });
export type FleetNeighbour = Decoded<typeof neighbour>;
const fleetOneShape = d.object({
  spacecraft,
  prev: d.nullable(neighbour),
  next: d.nullable(neighbour),
});
export type FleetOne = Decoded<typeof fleetOneShape>;

/** `GET /fleet/spacecraft/:ref`: one full row and its neighbours; `ref` is an id or `scid:<n>`. */
export function fetchFleetSpacecraft(
  missionId: MissionId,
  ref: string,
  signal?: AbortSignal,
): Promise<ApiResult<FleetOne>> {
  return request(`${fleetPath(missionId)}/spacecraft/${encodeURIComponent(ref)}`, fleetOneShape, {
    timeoutMs: FLEET_TIMEOUT_MS,
    ...(signal ? { signal } : {}),
  });
}

const targetIdsShape = d.object({
  // bound: `@max_ids 2_000` (apps/cadence_web/lib/cadence_web/console/fleet/fleet_controller.ex:23,87)
  ids: d.array(spacecraftIdReader, 2_000),
  truncated: d.boolean,
});
export type TargetIds = Decoded<typeof targetIdsShape>;

/** `GET /fleet/ids`: the ids a filter keeps, worst first, at most 2,000 (Compose's target set). */
export function fetchTargetIds(
  missionId: MissionId,
  query: FleetQuery,
  signal?: AbortSignal,
): Promise<ApiResult<TargetIds>> {
  return request(
    `${fleetPath(missionId)}/ids?${fleetParams(query)}`,
    targetIdsShape,
    signal ? { signal } : {},
  );
}

/**
 * Identity reads: a spacecraft's name and SCID by id or SCID, and a search by name or SCID.
 * Contract: `GET /api/v1/missions/:mission_id/spacecraft/names`.
 */

/** The server's cap on `ids=` and `scids=` in one request. */
export const NAMES_CHUNK = 100;
/** Rows a search returns; the picker says "20 of 312" past it. */
export const SEARCH_LIMIT = 20;
const SEARCH_MAX = 50;

const nameRow = d.object({ id: spacecraftIdReader, name: d.string, scid: scidReader });
export type SpacecraftName = Decoded<typeof nameRow>;

/** A lookup by ids or SCIDs: unknown ones are absent, not an error. */
// bound: `ids=` and `scids=` take at most 100 (apps/cadence_web/lib/cadence_web/console/fleet/fleet_params.ex:12)
export const spacecraftNamesLookup = d.object({ names: d.array(nameRow, NAMES_CHUNK) });
/** A search: the rows of this page and how many match in all. */
export const spacecraftNamesSearch = d.object({
  // bound: search `limit` 1..50 (apps/cadence_fleet/lib/cadence/fleet/directory.ex:132,192)
  names: d.array(nameRow, SEARCH_MAX),
  matched: d.integer,
});
export type SpacecraftSearchPage = Readonly<{
  rows: readonly SpacecraftName[];
  matched: number;
  next: string | null;
}>;

export type NamesSelector =
  | Readonly<{ ids: readonly SpacecraftId[] }>
  | Readonly<{ scids: readonly Scid[] }>;

const base = (missionId: MissionId) =>
  `/missions/${encodeURIComponent(missionId)}/spacecraft/names`;

/**
 * `names?ids=` or `names?scids=` (at most `NAMES_CHUNK`). The server names archived craft too: a
 * saved scope or a past command may hold one, and it must show its name.
 */
export async function fetchSpacecraftNames(
  missionId: MissionId,
  selector: NamesSelector,
  signal?: AbortSignal,
): Promise<ApiResult<readonly SpacecraftName[]>> {
  const list =
    "ids" in selector ? `ids=${selector.ids.join(",")}` : `scids=${selector.scids.join(",")}`;
  const path = `${base(missionId)}?${list}`;
  const r = await request(path, spacecraftNamesLookup, signal === undefined ? {} : { signal });
  return r.ok ? { ok: true, value: r.value.names } : r;
}

/**
 * `names?q=&limit=`: name contains `q`, or SCID starts with it; sorted by name then id. `q` is always
 * sent, even empty: without it the server answers the whole-mission page (no `matched`, up to 500).
 */
export async function fetchSpacecraftSearch(
  missionId: MissionId,
  query: string,
  signal?: AbortSignal,
  cursor?: string,
): Promise<ApiResult<SpacecraftSearchPage>> {
  const params = new URLSearchParams({ q: query, limit: String(SEARCH_LIMIT) });
  if (cursor !== undefined) params.set("cursor", cursor);
  const r = await requestPage(
    `${base(missionId)}?${params.toString()}`,
    spacecraftNamesSearch,
    signal === undefined ? {} : { signal },
  );
  if (!r.ok) return r;
  const { value, nextCursor } = r.value;
  return { ok: true, value: { rows: value.names, matched: value.matched, next: nextCursor } };
}

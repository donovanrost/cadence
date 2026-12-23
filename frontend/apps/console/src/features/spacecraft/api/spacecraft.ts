import type { MissionId } from "@/api/index.ts";
import {
  decoders,
  requestPage,
  scid as scidReader,
  spacecraftId as spacecraftIdReader,
  type ApiResult,
  type Decoded,
  type Page,
  type Reader,
  type Scid,
  type SpacecraftId,
} from "@/api/index.ts";
import type { SpacecraftSearchPage } from "@/features/fleet/index.ts";
import { approvalWithdrawnKey, type ApprovalWithdrawn } from "../configuration/withdrawn.ts";

/**
 * The Setup spacecraft directory, a page at a time (#796).
 * Contract: docs/apogee/api/setup.md, `GET /api/v1/missions/:mission_id/spacecraft`.
 */
const { array, boolean, integer, nullable, object, optional, string, timestamp, token } = decoders;

export type ProfileRef = Readonly<{ id: string; name: string | null; version: number }>;

export type SpacecraftRow = Readonly<{
  id: SpacecraftId;
  name: string;
  scid: Scid | null;
  noradId: number | null;
  plane: number | null;
  slot: number | null;
  profile: ProfileRef | null;
  routingRuleCount: number;
  /** Has a SCID, a profile and at least one enabled routing rule (server-decided). */
  ready: boolean;
  /** null: never heard since creation ("Awaiting first AOS"). */
  lastReceivedAt: string | null;
  /** E2b (#546; U109): its running revision's approval was withdrawn or rejected, else null. */
  approvalWithdrawn: ApprovalWithdrawn | null;
}>;

/**
 * api: `degraded` = the history store didn't answer, so last-received is live-only (may be
 * incomplete). A word this console doesn't know reads `unrecognized`, and a screen treats
 * anything but `ok` as "not known right now", never as nominal (QA-2519).
 */
export const telemetryFreshness = decoders.known(["ok", "degraded"] as const);
export type TelemetryFreshness = Decoded<typeof telemetryFreshness>;
/**
 * S9 (#313, U20): the server's SCIDs for adding spacecraft. `inUse` is every SCID taken in the
 * mission (live, archived, and staged in its active change set), sorted; `next` is the lowest free
 * one in 1..1023, null when none is.
 */
export type ServerScids = Readonly<{ next: number | null; inUse: readonly number[] }>;

/** The server's whole-mission counts (the subtitle's numbers), whatever filter is shown. */
export type DirectorySummary = Readonly<{
  total: number;
  profiles: number;
  withoutProfile: number;
  withoutScid: number;
  withoutRoute: number;
  /** Craft with no telemetry receipt yet ("awaiting first AOS"). */
  neverHeard: number;
}>;

/**
 * What a page carries besides its rows. The first page has the whole mission's `summary` and the
 * SCIDs; a later page leaves them out (#933), so they read null there (the list keeps the first
 * page's).
 */
export type DirectoryMeta = Readonly<{
  summary: DirectorySummary | null;
  telemetry: TelemetryFreshness;
  /** null when the server doesn't send them (before #313 S9's server half): the console guesses. */
  scids: ServerScids | null;
}>;

/** What Add checks a batch against: the server's SCIDs in use (the directory is never walked). */
export type MissionScids = Readonly<{
  telemetry: TelemetryFreshness;
  scids: ServerScids | null;
}>;

const profileRef = object({ id: token, name: nullable(string), version: integer });

const count: Reader<number> = (value, path = "") => {
  const n = integer(value, path);
  if (n < 0) throw new decoders.DecodeError(path, "non-negative integer");
  return n;
};

const directoryRow: Reader<SpacecraftRow> = (value, path = "") => {
  const raw = object({
    id: spacecraftIdReader,
    name: string,
    scid: nullable(scidReader),
    norad_id: nullable(integer),
    plane: nullable(integer),
    slot: nullable(integer),
    profile: nullable(profileRef),
    routing_rule_count: count,
    ready: boolean,
    last_received_at: nullable(timestamp),
    approval_withdrawn: approvalWithdrawnKey,
  })(value, path);
  // `ready` is defined by the contract; a row claiming ready without its parts is malformed.
  if (raw.ready && (raw.scid === null || raw.profile === null || raw.routing_rule_count === 0))
    throw new decoders.DecodeError(
      `${path}.ready`,
      "false without a SCID, profile or routing rule",
    );
  return {
    id: raw.id,
    name: raw.name,
    scid: raw.scid,
    noradId: raw.norad_id,
    plane: raw.plane,
    slot: raw.slot,
    profile: raw.profile,
    routingRuleCount: raw.routing_rule_count,
    ready: raw.ready,
    lastReceivedAt: raw.last_received_at,
    approvalWithdrawn: raw.approval_withdrawn,
  };
};

const scidValue: Reader<number> = (value, path = "") => {
  const n = integer(value, path);
  if (n < 0 || n > 1023) throw new decoders.DecodeError(path, "SCID from 0 to 1023");
  return n;
};
const summaryReader: Reader<DirectorySummary> = (value, path = "") => {
  const raw = object({
    total: count,
    profiles: count,
    without_profile: count,
    without_scid: count,
    without_routing_rule: count,
    awaiting_first_aos: count,
  })(value, path);
  return {
    total: raw.total,
    profiles: raw.profiles,
    withoutProfile: raw.without_profile,
    withoutScid: raw.without_scid,
    withoutRoute: raw.without_routing_rule,
    neverHeard: raw.awaiting_first_aos,
  };
};

/** The most rows one page carries (the server's cap). */
export const DIRECTORY_PAGE_SIZE = 500;

const directoryFields = object({
  // bound: one page, at most 500 rows (apps/cadence_workspace/lib/cadence/workspace/spacecraft_directory.ex:22)
  spacecraft: array(directoryRow, DIRECTORY_PAGE_SIZE),
  summary: optional(summaryReader),
  telemetry: telemetryFreshness,
  next_free_scid: optional(nullable(scidValue)),
  // bound: distinct SCIDs, 0 to 1023 (apps/cadence_fleet/lib/cadence/fleet/spacecraft/config_kinds/spacecraft.ex:69)
  scids_in_use: optional(array(scidValue, 1024)),
});

/** The lowest of 1..1023 not in `inUse` (0 is never suggested); null when none is free. */
export function lowestFreeScid(inUse: readonly number[]): number | null {
  const taken = new Set(inUse);
  for (let scid = 1; scid <= 1023; scid += 1) if (!taken.has(scid)) return scid;
  return null;
}

/** One page: its rows and what every page carries. */
export type DirectoryPage = Readonly<{ rows: readonly SpacecraftRow[]; meta: DirectoryMeta }>;

export const directoryPageReader: Reader<DirectoryPage> = (value, path = "") => {
  const raw = directoryFields(value, path);
  return {
    rows: raw.spacecraft,
    meta: {
      summary: raw.summary ?? null,
      telemetry: raw.telemetry,
      // Readers first: without the list the console keeps its own guess; with it, the server's next.
      scids:
        raw.scids_in_use === undefined
          ? null
          : {
              // Defined by the list (api docs); derived from it if the server ever leaves it out.
              next:
                raw.next_free_scid === undefined
                  ? lowestFreeScid(raw.scids_in_use)
                  : raw.next_free_scid,
              inUse: raw.scids_in_use,
            },
    },
  };
};

/** The directory's search and paging, as the server reads them. */
function directoryPath(
  missionId: MissionId,
  query: string,
  cursor: string | null,
  limit: number,
): string {
  const params = new URLSearchParams({ limit: String(limit) });
  const q = query.trim();
  if (q !== "") params.set("q", q);
  if (cursor !== null) params.set("cursor", cursor);
  return `/missions/${encodeURIComponent(missionId)}/spacecraft?${params.toString()}`;
}

/** One directory page for `usePagedQuery`: the key is the mission and the filter text. */
export async function fetchDirectoryPage(
  key: Readonly<{ missionId: MissionId; query: string }>,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<SpacecraftRow, DirectoryMeta>>> {
  const r = await requestPage(
    directoryPath(key.missionId, key.query, cursor, 200),
    directoryPageReader,
    { signal },
  );
  if (!r.ok) return r;
  // The first page always carries the mission's counts; one without them is malformed.
  if (cursor === null && r.value.value.meta.summary === null)
    return { ok: false, error: { kind: "malformed", message: "the first page has no summary" } };
  return {
    ok: true,
    value: { items: r.value.value.rows, next: r.value.nextCursor, meta: r.value.value.meta },
  };
}

/**
 * What the Add flow checks a batch against: the telemetry freshness and the server's SCIDs in use
 * (every active, archived and staged one, bounded at 1,024), from the first page of the directory with
 * one row asked for. The names are the server's to check at stage time; the console never walks the
 * directory (R50c, QA-2511).
 */
export async function fetchScidsInUse(
  missionId: MissionId,
  signal: AbortSignal,
): Promise<ApiResult<MissionScids>> {
  const r = await requestPage(directoryPath(missionId, "", null, 1), directoryPageReader, {
    signal,
  });
  if (!r.ok) return r;
  const { meta } = r.value.value;
  return { ok: true, value: { telemetry: meta.telemetry, scids: meta.scids } };
}

/**
 * The spacecraft on one profile, searched: the directory's `?q=` (name, profile name or SCID) kept to
 * the profile, 20 at most, shaped like the names search so `SpacecraftPicker` reads it. With no text it
 * asks for the profile's own name, which the directory matches, so the first rows are its craft.
 */
export function profileSpacecraftSearch(
  profileId: string,
  profileName: string,
): (
  missionId: MissionId,
  query: string,
  signal?: AbortSignal,
  cursor?: string,
) => Promise<ApiResult<SpacecraftSearchPage>> {
  return async (missionId, query, signal) => {
    const text = query.trim() === "" ? profileName : query.trim();
    const r = await requestPage(
      directoryPath(missionId, text, null, DIRECTORY_PAGE_SIZE),
      directoryPageReader,
      signal === undefined ? {} : { signal },
    );
    if (!r.ok) return r;
    const mine = r.value.value.rows.filter(
      (row): row is typeof row & { scid: Scid } =>
        row.profile?.id === profileId && row.scid !== null,
    );
    return {
      ok: true,
      value: {
        rows: mine.slice(0, 20).map((row) => ({ id: row.id, name: row.name, scid: row.scid })),
        matched: mine.length,
        next: null,
      },
    };
  };
}

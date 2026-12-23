import { scid as scidReader, spacecraftId as spacecraftIdReader } from "@/api/index.ts";
import type { Fleet, FleetSpacecraft, MatchedCounts } from "./api.ts";

/** Typed test builders (code standard: fixtures through typed values, not assertions). */

export function spacecraftRow(
  scid: number,
  overrides: Partial<FleetSpacecraft> = {},
): FleetSpacecraft {
  const name = `EARENDIL-${String(scid).padStart(3, "0")}`;
  return {
    id: spacecraftIdReader(`spacecraft-${name.toLowerCase()}`),
    name,
    scid: scidReader(scid),
    profile: { id: "profile-earendil-block-1", name: "Earendil Block 1", version: 1 },
    plane: Math.floor((scid - 1) / 25) + 1,
    slot: ((scid - 1) % 25) + 1,
    phase_deg: ((scid - 1) % 25) * 14.4,
    operational_phase: "routine",
    state: "nominal",
    limit_state: "nominal",
    violating_points: 0,
    worst_point: null,
    last_received_at: "2026-11-08T02:41:15Z",
    stale: false,
    in_contact: null,
    next_aos_at: null,
    last_los_at: null,
    ...overrides,
  };
}

/** A fleet whose counts are computed from the rows, so it always satisfies the decoder. */
export function fleetOf(rows: readonly FleetSpacecraft[], overrides: Partial<Fleet> = {}): Fleet {
  const n = (state: FleetSpacecraft["state"]) => rows.filter((sc) => sc.state === state).length;
  return {
    telemetry: undefined,
    observed_at: "2026-11-08T02:41:17Z",
    stale_after_s: 900,
    last_received_at: "2026-11-08T02:41:15Z",
    counts: {
      total: rows.length,
      critical: n("critical"),
      caution: n("caution"),
      stale: n("stale"),
      nominal: n("nominal"),
      never_heard: n("never_heard"),
      fresh: rows.filter((sc) => !sc.stale && sc.state !== "never_heard").length,
      in_contact: null,
      passes_next_2h: null,
      critical_delta_1h: null,
    },
    commands: { queued: 0, in_flight: 0, failed: 0, approval_pending: 0, awaiting_viewer: 0 },
    limits: { configured: true },
    planes: [...new Set(rows.flatMap((sc) => (sc.plane === null ? [] : [sc.plane])))].sort(
      (a, b) => a - b,
    ),
    spacecraft: rows,
    ...overrides,
  };
}

/** The counts of `rows` as `matched_counts` carries them (R66). */
export function matchedCountsOf(rows: readonly FleetSpacecraft[]): MatchedCounts {
  const { passes_next_2h: _passes, critical_delta_1h: _delta, ...counts } = fleetOf(rows).counts;
  return counts;
}

/** A fleet page as the server sends it: `GET /fleet` data (envelope, `matched`, rows). */
export function pageBody(rows: readonly FleetSpacecraft[], matched: number = rows.length) {
  return { ...fleetOf(rows), matched, matched_counts: matchedCountsOf(rows) };
}

/** The compact layout row of a spacecraft, as `GET /fleet/layout` and the push carry it. */
export function layoutOf(sc: FleetSpacecraft) {
  return {
    id: sc.id,
    scid: sc.scid,
    name: sc.name,
    plane: sc.plane,
    slot: sc.slot,
    phase_deg: sc.phase_deg,
    state: sc.state,
    in_contact: sc.in_contact,
    profile_id: sc.profile?.id ?? null,
    last_received_at: sc.last_received_at,
    worst_point:
      sc.worst_point === null
        ? null
        : {
            point_name: sc.worst_point.point_name,
            source: sc.worst_point.source,
            evaluated_at: sc.worst_point.evaluated_at,
          },
  };
}

/**
 * A fake `fetch` that answers by path: `answers` maps a path (no query) to a body, or to a function
 * of the request's URL. Records every URL asked, so a test says what was read and what was not.
 */
type Answer = object | ((url: URL) => object);

export function fakeServer(answers: Readonly<Record<string, Answer>>): {
  asked: URL[];
  stub: typeof fetch;
} {
  const asked: URL[] = [];
  const stub = (input: unknown) => {
    const url = new URL(String(input), "http://x");
    asked.push(url);
    const path = url.pathname.replace(/^\/api\/v1\/missions\/[^/]+/, "");
    const answer = answers[path];
    if (answer === undefined)
      return Promise.resolve(Response.json({ error: { code: "nope" } }, { status: 404 }));
    return Promise.resolve(Response.json(typeof answer === "function" ? answer(url) : answer));
  };
  return { asked, stub: stub as typeof fetch };
}

/** A layout read the way the server answers it, with `extra` rows past the reader's 20,000 (QA-2416). */
export async function cutLayoutOf(extra: number) {
  const { decode } = await import("@/api/index.ts");
  const { fleetLayoutReader } = await import("./api.ts");
  const rows = Array.from({ length: 20_000 + extra }, (_, i) => layoutOf(spacecraftRow(i + 1)));
  const read = decode(fleetLayoutReader, { observed_at: "2026-11-08T02:41:17Z", rows });
  if (!read.ok) throw new Error(read.error.message);
  return read.value;
}

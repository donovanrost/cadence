import {
  decoders as d,
  requestPage,
  scid as scidReader,
  spacecraftId as spacecraftIdReader,
  type ApiResult,
  type Decoded,
  type MissionId,
  type Page,
  type PointId,
  type SpacecraftLocator,
} from "@/api/index.ts";
import { valueReader } from "../sample/api.ts";

/**
 * #695: a point's raw observations, unbucketed, newest first, paged in the database (ops.md ›
 * observations, #1241). What is behind a chart bucket: when each sample happened and arrived, its
 * revision, and what the charts make of it. There's no total; the footer says how many are shown.
 */

/** As recorded (the filter's vocabulary). */
export const validities = ["canonical", "superseded", "conflict", "duplicate", "advisory"] as const;
export type Validity = (typeof validities)[number];
/** What the data-management decisions made of it: the recorded states plus `not_selected`. */
export const effectives = [...validities, "not_selected"] as const;
export type Effective = (typeof effectives)[number];
export const timeAxes = ["generation", "receipt"] as const;
export type TimeAxis = (typeof timeAxes)[number];

const observation = d.object({
  sample_id: d.token,
  spacecraft: d.object({
    id: spacecraftIdReader,
    // free-text: the spacecraft's display name
    name: d.nullable(d.string),
    scid: d.nullable(scidReader),
  }),
  observed_at: d.timestamp,
  generation_time: d.nullable(d.timestamp),
  receipt_time: d.timestamp,
  /** Receipt minus generation (#1270): a measurement, not a verdict; null without a generation time. */
  receipt_delay_ms: d.nullable(d.integer),
  raw_value: valueReader,
  engineering_value: valueReader,
  quality: d.knownText(["good", "suspect", "bad"] as const),
  validity: d.knownText(validities),
  revision: d.nullable(d.integer),
  effective: d.knownText(effectives),
  packet_id: d.nullable(d.token),
  evidence_id: d.nullable(d.token),
  source_endpoint: d.nullable(
    // free-text: the endpoint's label
    d.object({ id: d.token, label: d.nullable(d.string) }),
  ),
  realm: d.knownText(["flight", "rehearsal", "replay", "simulation"] as const),
});
export type Observation = Decoded<typeof observation>;

/** A page holds at most this many (ops.md: limit 1–200). */
export const OBSERVATION_PAGE_LIMIT = 100;
const pageReader = d.object({
  // free-text: the point's unit
  unit: d.nullable(d.string),
  // bound: `limit` 1..200 (apps/cadence_web/lib/cadence_web/console/telemetry/observation_controller.ex:98)
  observations: d.array(observation, 200),
});

export type ObservationsKey = Readonly<{
  missionId: MissionId;
  pointId: PointId;
  spacecraftId: SpacecraftLocator;
  from: string;
  to: string;
  axis: TimeAxis;
  /** In the vocabulary's order; all of them is the server's default and isn't sent. */
  validity: readonly Validity[];
}>;

export function observationsPath(key: ObservationsKey, cursor: string | null): string {
  const q = new URLSearchParams({
    spacecraft_id: key.spacecraftId,
    from: key.from,
    to: key.to,
    time_axis: key.axis,
    limit: String(OBSERVATION_PAGE_LIMIT),
  });
  if (key.validity.length < validities.length) q.set("validity", key.validity.join(","));
  if (cursor !== null) q.set("cursor", cursor);
  return `/missions/${encodeURIComponent(key.missionId)}/telemetry/points/${encodeURIComponent(key.pointId)}/observations?${q.toString()}`;
}

/** One page after `cursor`; `meta` is the point's unit, the same on every page. */
export async function fetchObservations(
  key: ObservationsKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<Observation, Readonly<{ unit: string | null }>>>> {
  const r = await requestPage(observationsPath(key, cursor), pageReader, { signal });
  return r.ok
    ? {
        ok: true,
        value: {
          items: r.value.value.observations,
          next: r.value.nextCursor,
          meta: { unit: r.value.value.unit },
        },
      }
    : r;
}

import type { PointId } from "@/api/index.ts";
import type { MissionId } from "@/api/index.ts";
import {
  spacecraftId as spacecraftIdReader,
  type SpacecraftId,
  type SpacecraftLocator,
  decoders as d,
  request,
  type ApiResult,
  type Decoded,
  pointId as pointIdReader,
} from "@/api/index.ts";
import { thresholdsReader } from "@/features/alarms/index.ts";
import type { TimeAxis } from "./observations/api.ts";

/** Contracts: docs/apogee/api/ops.md, M10 (history) and M11 (limit intervals). */

export type HistoryWindow = Readonly<{ from: Date; to: Date }>;

const bucket = d.object({
  t: d.timestamp,
  t_end: d.timestamp,
  min: d.number,
  max: d.number,
  /** The last value in the bucket: the line of a bucketed read. */
  last: d.number,
  mean: d.number,
  count: d.integer,
});

/**
 * How the server answered: `raw` when the window held no more samples than one read returns (the
 * buckets are only the chart's width), `bucketed` when it held more and the store aggregated it.
 */
const resolutions = ["raw", "bucketed"] as const;
const resolution = d.known(resolutions);

const historyShape = d.object({
  point_id: pointIdReader,
  unit: d.nullable(d.string),
  description: d.nullable(d.string),
  spacecraft_id: d.nullable(spacecraftIdReader),
  from: d.timestamp,
  to: d.timestamp,
  bucket_width_ms: d.integer,
  truncated: d.boolean,
  resolution,
  // bound: `max_points` 1..2_000 (apps/cadence_web/lib/cadence_web/console/window_params.ex:13,74)
  buckets: d.array(bucket, 2_000),
});

/** Validates what the chart relies on: min ≤ mean ≤ max and buckets in time order. */
export const historyReader: d.Reader<Decoded<typeof historyShape>> = (value, path = "") => {
  const history = historyShape(value, path);
  let previous = -Infinity;
  history.buckets.forEach((b, i) => {
    if (!(b.min <= b.mean && b.mean <= b.max && b.min <= b.last && b.last <= b.max))
      throw new d.DecodeError(`buckets[${i}]`, "min ≤ mean, last ≤ max");
    const t = Date.parse(b.t);
    if (t < previous) throw new d.DecodeError(`buckets[${i}].t`, "ascending time");
    previous = t;
  });
  return history;
};
export type History = Decoded<typeof historyReader>;

const interval = d.object({
  from: d.timestamp,
  to: d.nullable(d.timestamp),
  limit_set_name: d.nullable(d.string),
  limit_definition_id: d.nullable(d.token),
  limit_definition_version: d.nullable(d.integer),
  // A limit definition's scope_type is an open string column; these are the ones in use.
  scope: d.object({
    type: d.knownText(["mission", "spacecraft", "link", "transport"] as const),
    ref: d.nullable(d.token),
  }),
  thresholds: thresholdsReader,
});

export const intervalsReader = d.object({
  point_id: pointIdReader,
  spacecraft_id: d.nullable(spacecraftIdReader),
  from: d.timestamp,
  to: d.timestamp,
  // One interval per limit generation and scope in the window; a long window thins it, never fails it.
  intervals: d.cut(interval, 1_000, "Limit intervals"),
  // The server read at most 200 generations of the window (limit_bands.ex:31,62-68): older limits are not in `intervals`.
  truncated: d.boolean,
});
export type LimitIntervals = Decoded<typeof intervalsReader>;

const pointPath = (missionId: MissionId, prefix: string, pointId: PointId) =>
  `/missions/${encodeURIComponent(missionId)}/${prefix}/points/${encodeURIComponent(pointId)}`;

function windowQuery(
  window: HistoryWindow,
  spacecraftId: SpacecraftLocator,
  extra: Record<string, string>,
) {
  return new URLSearchParams({
    spacecraft_id: spacecraftId,
    from: window.from.toISOString(),
    to: window.to.toISOString(),
    ...extra,
  }).toString();
}

export function fetchHistory(
  missionId: MissionId,
  pointId: PointId,
  spacecraftId: SpacecraftLocator,
  window: HistoryWindow,
  signal?: AbortSignal,
  /** #695: bucket by when samples were generated (the default) or received. */
  axis: TimeAxis = "generation",
): Promise<ApiResult<History>> {
  const query = windowQuery(window, spacecraftId, { max_points: "400", time_axis: axis });
  return request(
    `${pointPath(missionId, "telemetry", pointId)}/history?${query}`,
    historyReader,
    signal ? { signal } : {},
  );
}

export const historiesReader = d.object({
  point_id: pointIdReader,
  from: d.timestamp,
  to: d.timestamp,
  bucket_width_ms: d.integer,
  // bound: `@max_spacecraft 50` (apps/cadence_web/lib/cadence_web/console/telemetry/point_controller.ex:30,47)
  series: d.array(
    d.object({
      spacecraft_id: spacecraftIdReader,
      resolution,
      // bound: `max_points` 1..2_000 (apps/cadence_web/lib/cadence_web/console/window_params.ex:13,74)
      buckets: d.array(bucket, 2_000),
    }),
    50,
  ),
});
export type Histories = Decoded<typeof historiesReader>;

/** The most spacecraft one `histories` read answers (server limit). */
export const MAX_HISTORIES = 50;

/**
 * One point over one window for several spacecraft in ONE request (the sister sparks, QA-2411):
 * a series per spacecraft in request order, empty when it has no samples.
 */
export function fetchHistories(
  missionId: MissionId,
  pointId: PointId,
  spacecraftIds: readonly SpacecraftId[],
  window: HistoryWindow,
  maxPoints: number,
  signal?: AbortSignal,
): Promise<ApiResult<Histories>> {
  const query = new URLSearchParams({
    spacecraft_ids: spacecraftIds.slice(0, MAX_HISTORIES).join(","),
    from: window.from.toISOString(),
    to: window.to.toISOString(),
    max_points: String(maxPoints),
  }).toString();
  return request(
    `${pointPath(missionId, "telemetry", pointId)}/histories?${query}`,
    historiesReader,
    signal ? { signal } : {},
  );
}

export function fetchLimitIntervals(
  missionId: MissionId,
  pointId: PointId,
  spacecraftId: SpacecraftLocator,
  window: HistoryWindow,
  signal?: AbortSignal,
): Promise<ApiResult<LimitIntervals>> {
  const query = windowQuery(window, spacecraftId, {});
  return request(
    `${pointPath(missionId, "limits", pointId)}/intervals?${query}`,
    intervalsReader,
    signal ? { signal } : {},
  );
}

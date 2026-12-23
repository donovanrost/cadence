import type { MissionId, SpacecraftLocator } from "@/api/index.ts";
import {
  decoders as d,
  pointId as pointIdReader,
  request,
  spacecraftId as spacecraftIdReader,
  type ApiResult,
  type Decoded,
} from "@/api/index.ts";
import { alarmReader, episodeDetailReader, episodeReader } from "@/features/alarms/index.ts";
import { episodeHistoryReader } from "../history/api.ts";
import { historiesReader, historyReader, intervalsReader, type HistoryWindow } from "../api.ts";

/**
 * The alarm context (QA-9401): what Investigate, History and the phone alarm tab read once they know
 * the point, in one request. Every section is the body of the read it stands in for, so the readers
 * are the ones those reads use. A trend section the server could not read is `null` and named in
 * `unavailable`; the tab then reads that one itself, as it does after a failure.
 */

const trendSections = ["history", "intervals"] as const;

const trend = d.object({
  history: d.nullable(historyReader),
  intervals: d.nullable(intervalsReader),
  // bound: one entry per trend section, two (`trendSections`)
  unavailable: d.array(d.known(trendSections), 2),
});

export const alarmContextReader = d.object({
  spacecraft_id: spacecraftIdReader,
  /** The craft's picked active alarm, a `/alarms` row; null when it has none. */
  alarm: d.nullable(alarmReader),
  /** The point the trend is of: the alarm's, else the newest cleared episode's. */
  point: d.nullable(d.object({ id: pointIdReader, name: d.string, unit: d.nullable(d.string) })),
  /** The open episode behind `alarm`, with its events. */
  episode: d.nullable(episodeDetailReader),
  /** With no alarm: the newest cleared episode. */
  resolved: d.nullable(episodeReader),
  trend: d.nullable(trend),
  /** `sisters=1` only: the plane's other craft alarming on the point (the phone's line). */
  sisters: d.nullable(
    d.object({
      plane: d.nullable(d.integer),
      total: d.integer,
      /** `sisters=panel`: the first twelve sisters' last six hours of the point. */
      sparks: d.optional(d.nullable(historiesReader)),
    }),
  ),
});
export type AlarmContext = Decoded<typeof alarmContextReader>;

export const episodeContextReader = d.object({
  spacecraft_id: spacecraftIdReader,
  /** The episode History opens on; the tab compares it with its own pick. */
  episode_id: d.nullable(d.token),
  window: d.nullable(d.object({ from: d.timestamp, to: d.timestamp })),
  trend: d.nullable(trend),
  occurrences: d.nullable(episodeHistoryReader),
});
export type EpisodeContext = Decoded<typeof episodeContextReader>;

const path = (missionId: MissionId, craft: SpacecraftLocator) =>
  `/missions/${encodeURIComponent(missionId)}/spacecraft/${encodeURIComponent(craft)}/alarm-context`;

/** Resolution of the trend, as `fetchHistory` asks for it. */
const MAX_POINTS = "400";

export function fetchAlarmContext(
  missionId: MissionId,
  craft: SpacecraftLocator,
  query: Readonly<{
    window: HistoryWindow;
    /** `?alarm=` and `?point=` of the link, in `pickAlarm`'s precedence. */
    alarm?: string | null;
    point?: string | null;
    /** `count`: the plane's other craft alarming on the point (phone); `panel`: and their sparklines. */
    sisters?: "count" | "panel" | undefined;
  }>,
  signal?: AbortSignal,
): Promise<ApiResult<AlarmContext>> {
  const params = new URLSearchParams({
    from: query.window.from.toISOString(),
    to: query.window.to.toISOString(),
    max_points: MAX_POINTS,
  });
  if (query.alarm) params.set("alarm", query.alarm);
  if (query.point) params.set("point", query.point);
  if (query.sisters) params.set("sisters", query.sisters === "panel" ? "panel" : "1");
  return request(
    `${path(missionId, craft)}?${params.toString()}`,
    alarmContextReader,
    signal ? { signal } : {},
  );
}

export function fetchEpisodeContext(
  missionId: MissionId,
  craft: SpacecraftLocator,
  query: Readonly<{ episode?: string | null }>,
  signal?: AbortSignal,
): Promise<ApiResult<EpisodeContext>> {
  const params = new URLSearchParams({ subject: "episode", max_points: MAX_POINTS });
  if (query.episode) params.set("episode", query.episode);
  return request(
    `${path(missionId, craft)}?${params.toString()}`,
    episodeContextReader,
    signal ? { signal } : {},
  );
}

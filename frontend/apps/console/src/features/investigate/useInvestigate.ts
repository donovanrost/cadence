import type { PointId } from "@/api/index.ts";
import { computed, type Ref } from "vue";
import {
  useRemoteQuery,
  type MissionId,
  type SpacecraftId,
  type SpacecraftLocator,
} from "@/api/index.ts";
import { focusIds } from "./focus.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import {
  fetchAlarms,
  fetchEpisode,
  fetchEpisodes,
  useAlarmPages,
  type Episode,
  type EpisodeDetail,
} from "@/features/alarms/index.ts";
import { fetchEvents } from "@/features/timeline/index.ts";
import { fetchHistory, fetchLimitIntervals } from "./api.ts";
import { trendKey, type AlarmSeed, type Take } from "./useAlarmContext.ts";
import { lastCleared, rangeWindow, type RangeKey } from "./model.ts";

const PAGE = 200;

/**
 * useRemoteQuery compares keys by value, so each key is a typed object (typing §12 A4) and the
 * MissionId stays one on its way to the request (§12C).
 */

/**
 * Active alarms of one spacecraft (B1, title tag), worst first, in pages: `more()` loads the next
 * 200, and the screen says when it holds only part of them (#827).
 */
export function useSpacecraftAlarms(missionId: Ref<MissionId>, spacecraftId: Ref<string | null>) {
  return useAlarmPages(missionId, () =>
    spacecraftId.value ? { state: "active", spacecraftId: spacecraftId.value, limit: PAGE } : null,
  );
}

/** The sisters' read: who, on which point, in which plane (null: nothing to ask). */
export type SisterQuery = Readonly<{ pointId: PointId; plane: number; spacecraftId: string }>;

/**
 * B4 sisters: the active alarms on one point in one plane, other than this spacecraft's, in pages.
 * The server filters by plane (the plane is its own spacecraft) and counts them (`total`); `limit`
 * 1 is a count. Never the mission's alarms.
 */
export function useSisterAlarms(
  missionId: Ref<MissionId>,
  sister: Ref<SisterQuery | null>,
  limit = PAGE,
) {
  return useAlarmPages(missionId, () =>
    sister.value
      ? {
          state: "active",
          pointId: sister.value.pointId,
          plane: sister.value.plane,
          excludeSpacecraftId: sister.value.spacecraftId,
          limit,
        }
      : null,
  );
}

/** The sisters' read by the spacecraft's own name (R120): the server finds its plane and its alarm's point. */
export type SistersOfQuery = Readonly<{
  craft: string;
  alarm: string | null;
  point: string | null;
}>;

/**
 * `useSisterAlarms` for a spacecraft named by SCID: it goes out at setup, beside the craft's row and
 * its alarms, because it needs neither its plane nor its point (QA-9401). Same pages, same totals.
 */
export function useSistersOfAlarms(missionId: Ref<MissionId>, query: Ref<SistersOfQuery | null>) {
  return useAlarmPages(missionId, () =>
    query.value
      ? {
          state: "active",
          sistersOf: query.value.craft,
          ...(query.value.alarm ? { alarm: query.value.alarm } : {}),
          ...(query.value.point ? { point: query.value.point } : {}),
          limit: PAGE,
        }
      : null,
  );
}

/**
 * How many other craft of the plane alarm on the point (the phone's sister line): live, refetched on
 * a change of alarms or limits like any list. Its first value may be the alarm context's count (QA-9401);
 * every later read is the server's count by the spacecraft's name, on the point the screen shows.
 */
export function useSisterCount(
  missionId: Ref<MissionId>,
  craft: Ref<string | null>,
  point: Ref<PointId | null>,
  seed?: Take<number>,
) {
  const key = computed(() =>
    craft.value && point.value ? { m: missionId.value, c: craft.value, p: point.value } : null,
  );
  const query = useRemoteQuery(key, async (k, signal) => {
    const held = seed?.(k.p);
    if (held) return held;
    const read = await fetchAlarms(
      k.m,
      { state: "active", sistersOf: k.c, point: k.p, limit: 1 },
      signal,
    );
    return read.ok ? { ok: true as const, value: read.value.total } : read;
  });
  useMissionInvalidation(missionId, ["alarms", "limits"], query.refetch, { together: true });
  return query;
}

/**
 * The spacecraft's newest cleared episode (null when it has none): the "back in limits" of a craft
 * with no alarm. The first value may be the context's; a change of alarms refetches it in place.
 */
export function useResolvedEpisode(
  missionId: Ref<MissionId>,
  craft: Ref<SpacecraftLocator | null>,
  /** True once the alarm context has answered (it decides whether a first read is needed at all). */
  ready: Ref<boolean>,
  seed?: Take<Episode | null>,
) {
  const key = computed(() =>
    ready.value && craft.value ? { m: missionId.value, sc: craft.value } : null,
  );
  const query = useRemoteQuery(key, async (k, signal) => {
    const held = seed?.("resolved");
    if (held) return held;
    const read = await fetchEpisodes(
      k.m,
      { spacecraftId: k.sc, state: "cleared", limit: 1 },
      signal,
    );
    return read.ok ? { ok: true as const, value: lastCleared(read.value.episodes) } : read;
  });
  useMissionInvalidation(missionId, ["alarms"], query.refetch, { together: true });
  return query;
}

/**
 * History + limit intervals for the chart. The window is computed when each fetch starts and
 * read back from the response (`from`/`to`), so a refetch slides the window forward.
 */
export function usePointTrend(
  missionId: Ref<MissionId>,
  spacecraftId: Ref<SpacecraftLocator | null>,
  pointId: Ref<PointId | null>,
  range: Ref<RangeKey>,
  /** The id for live focus, when the row is known (the read itself goes by `spacecraftId`). */
  focusId?: Ref<SpacecraftId | null>,
  /** The alarm context's first answer for these two reads (QA-9401); later reads are HTTP. */
  seed?: Pick<AlarmSeed, "history" | "intervals">,
) {
  type TrendKey = Readonly<{ m: MissionId; sc: SpacecraftLocator; p: PointId; r: RangeKey }>;
  const key = computed((): TrendKey | null =>
    spacecraftId.value && pointId.value
      ? { m: missionId.value, sc: spacecraftId.value, p: pointId.value, r: range.value }
      : null,
  );
  const history = useRemoteQuery(
    key,
    async (k, signal) =>
      seed?.history(trendKey(k.p, k.r)) ??
      (await fetchHistory(k.m, k.p, k.sc, toWindow(k.r), signal)),
  );
  const intervals = useRemoteQuery(
    key,
    async (k, signal) =>
      seed?.intervals(trendKey(k.p, k.r)) ??
      (await fetchLimitIntervals(k.m, k.p, k.sc, toWindow(k.r), signal)),
  );
  // One tick for both (QA-12501): neither waits for the row or for the other, and a stream of
  // pushes is one refetch of each per window.
  useMissionInvalidation(missionId, ["telemetry"], history.refetch, {
    together: true,
    focus: {
      spacecraftIds: () =>
        spacecraftId.value ? focusIds(focusId?.value, spacecraftId.value) : null,
    },
  });
  useMissionInvalidation(missionId, ["limits"], intervals.refetch, { together: true });
  return { history, intervals };
}

function toWindow(range: RangeKey) {
  const window = rangeWindow(range, new Date());
  return { from: new Date(window.from), to: new Date(window.to) };
}

/** Alarm episodes of one spacecraft (lifecycle: status, ack, assignee) and the viewer's permissions. */
export function useSpacecraftEpisodes(missionId: Ref<MissionId>, spacecraftId: Ref<string | null>) {
  const key = computed(() =>
    spacecraftId.value ? { m: missionId.value, sc: spacecraftId.value } : null,
  );
  const query = useRemoteQuery(key, (k, signal) => {
    return fetchEpisodes(k.m, { spacecraftId: k.sc }, signal);
  });
  useMissionInvalidation(missionId, ["alarms"], query.refetch, { together: true });
  return query;
}

/** One episode with its events (B2 and the escalation notice). */
export function useEpisodeDetail(
  missionId: Ref<MissionId>,
  episodeId: Ref<string | null>,
  /** The alarm context's first answer (QA-9401); later reads are HTTP. */
  seed?: Take<EpisodeDetail>,
) {
  const key = computed(() => (episodeId.value ? { m: missionId.value, e: episodeId.value } : null));
  const query = useRemoteQuery(
    key,
    async (k, signal) => seed?.(k.e) ?? (await fetchEpisode(k.m, k.e, signal)),
  );
  useMissionInvalidation(missionId, ["alarms"], query.refetch, { together: true });
  return query;
}

/** The spacecraft's mission events over the last 24 h (B2), newest first. */
export function useSpacecraftEvents(missionId: Ref<MissionId>, spacecraftId: Ref<string | null>) {
  const key = computed(() =>
    spacecraftId.value ? { m: missionId.value, sc: spacecraftId.value } : null,
  );
  const query = useRemoteQuery(key, (k, signal) => {
    const to = new Date();
    return fetchEvents(
      k.m,
      { from: new Date(to.getTime() - 86_400_000), to, spacecraftId: k.sc },
      signal,
    );
  });
  useMissionInvalidation(missionId, ["events", "alarms"], query.refetch, { together: true });
  return query;
}

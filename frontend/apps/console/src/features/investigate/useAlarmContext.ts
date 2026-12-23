import { computed, type ComputedRef, type Ref } from "vue";
import {
  useRemoteQuery,
  type ApiResult,
  type MissionId,
  type PointId,
  type RemoteState,
  type SpacecraftLocator,
} from "@/api/index.ts";
import type { Episode, EpisodeDetail } from "@/features/alarms/index.ts";
import {
  fetchAlarmContext,
  fetchEpisodeContext,
  type AlarmContext,
  type EpisodeContext,
} from "./alarmContext/api.ts";
import type { Histories, History, LimitIntervals } from "./api.ts";
import type { EpisodeHistory } from "./history/api.ts";
import { DEFAULT_RANGE, rangeWindow, type RangeKey } from "./model.ts";

type Held<T> = Readonly<{ key: string; value: T }>;
/** What one context read holds for a section, taken once for the key it was read for. */
export type Take<T> = (key: string) => ApiResult<T> | null;

/** The key of a trend section: the point and the range the context read it for. */
export const trendKey = (point: PointId, range: RangeKey) => `${point}|${range}`;

/** The key of the sparklines: the point and the spacecraft drawn, in any order. */
export const sparkKey = (point: string, ids: readonly string[]) =>
  `${point}|${[...ids].sort().join(",")}`;

/**
 * A held section older than this is never handed over: the context decides the first paint, not a
 * paint some seconds later (a read that waits for the list of sisters, say).
 */
export const SEED_MAX_AGE_MS = 10_000;

/** Sections whose consumer can only ask after another read has landed (the sparklines of the sisters). */
const LATE = new Set(["sparks"]);

/**
 * Hands each section of one context read to the read that owns it (QA-9401), for the consumer's
 * FIRST key only: the first time a consumer asks, the section is handed over if the key matches and
 * dropped either way. Every later ask (a retry, a refetch on a live change, another range, an
 * episode clicked away from and back to) is the read it always was. `settleFirstPaint` drops every
 * section no consumer has asked for yet (the late ones, the sparklines, stay for their own first ask
 * but expire with `SEED_MAX_AGE_MS`). A newer context read is a new hand-over.
 */
function handOver(stamp: () => unknown, receivedAt: () => number | null) {
  const decided = new Set<string>();
  let seen: unknown = undefined;
  let settled = false;
  const take =
    <T>(name: string, held: () => Held<T> | null): Take<T> =>
    (key) => {
      const now = stamp();
      if (seen !== now) {
        seen = now;
        decided.clear();
        settled = false;
      }
      if (decided.has(name) || (settled && !LATE.has(name))) return null;
      decided.add(name);
      const section = held();
      const at = receivedAt();
      if (section === null || section.key !== key) return null;
      if (at !== null && Date.now() - at > SEED_MAX_AGE_MS) return null;
      return { ok: true, value: section.value };
    };
  return { take, settleFirstPaint: () => void (settled = true) };
}

export type AlarmSeed = Readonly<{
  history: Take<History>;
  intervals: Take<LimitIntervals>;
  /** By episode id. */
  episode: Take<EpisodeDetail>;
  /** The sister sparklines (`sisters: "panel"`), by `sparkKey`: only for the sisters the server drew. */
  sparks: Take<Histories>;
  /** The sister count (`sisters: "count"`), by point id. */
  sisterCount: Take<number>;
  /** The newest cleared episode (null when the context found none), by "resolved". */
  resolved: Take<Episode | null>;
}>;

export type EpisodeSeed = Readonly<{
  /** All by episode id. */
  history: Take<History>;
  intervals: Take<LimitIntervals>;
  occurrences: Take<EpisodeHistory>;
}>;

const defaultWindow = () => {
  const w = rangeWindow(DEFAULT_RANGE, new Date());
  return { from: new Date(w.from), to: new Date(w.to) };
};

/**
 * Investigate and the phone: the craft's alarm context, read at setup beside the reads that do not
 * need the point. `settled` says it has answered, well or not: the reads that wait for the point stay
 * paused until then, so a failed context leaves the screen as it was before it (the alarm's own point
 * read afterwards), never blank and never read twice.
 */
export function useAlarmContext(
  missionId: Ref<MissionId>,
  craft: Ref<SpacecraftLocator | null>,
  hints: Ref<Readonly<{ alarm: string | null; point: string | null }>>,
  options: Readonly<{ sisters?: "count" | "panel" }> = {},
): Readonly<{
  state: Readonly<Ref<RemoteState<AlarmContext>>>;
  value: ComputedRef<AlarmContext | null>;
  failed: ComputedRef<boolean>;
  settled: ComputedRef<boolean>;
  seed: AlarmSeed;
  /** The first paint is done: sections nobody asked for yet are dropped, never handed over later. */
  settleFirstPaint: () => void;
}> {
  const key = computed(() =>
    craft.value
      ? { m: missionId.value, sc: craft.value, alarm: hints.value.alarm, point: hints.value.point }
      : null,
  );
  const query = useRemoteQuery(key, (k, signal) =>
    fetchAlarmContext(
      k.m,
      k.sc,
      {
        window: defaultWindow(),
        alarm: k.alarm,
        point: k.point,
        sisters: options.sisters,
      },
      signal,
    ),
  );
  const value = computed(() =>
    query.state.value.status === "ready" ? query.state.value.value : null,
  );
  const failed = computed(() => query.state.value.status === "failed");
  const settled = computed(() => value.value !== null || failed.value);
  const { take, settleFirstPaint } = handOver(
    () => query.state.value,
    () => (query.state.value.status === "ready" ? query.state.value.receivedAt.getTime() : null),
  );
  const point = () => value.value?.point?.id ?? null;
  const trend =
    <T>(pick: (t: NonNullable<AlarmContext["trend"]>) => T | null) =>
    (): Held<T> | null => {
      const id = point();
      const section = value.value?.trend ? pick(value.value.trend) : null;
      return id !== null && section !== null
        ? { key: trendKey(id, DEFAULT_RANGE), value: section }
        : null;
    };
  const seed: AlarmSeed = {
    history: take(
      "history",
      trend((t) => t.history),
    ),
    intervals: take(
      "intervals",
      trend((t) => t.intervals),
    ),
    episode: take("episode", () => {
      const episode = value.value?.episode ?? null;
      return episode ? { key: episode.id, value: episode } : null;
    }),
    sparks: take("sparks", () => {
      const sparks = value.value?.sisters?.sparks ?? null;
      return sparks
        ? {
            key: sparkKey(
              sparks.point_id,
              sparks.series.map((one) => one.spacecraft_id),
            ),
            value: sparks,
          }
        : null;
    }),
    sisterCount: take("sisterCount", () => {
      const ctx = value.value;
      return ctx?.alarm && ctx.sisters
        ? { key: ctx.alarm.point.id, value: ctx.sisters.total }
        : null;
    }),
    resolved: take("resolved", () =>
      value.value ? { key: "resolved", value: value.value.resolved } : null,
    ),
  };
  return { state: query.state, value, failed, settled, seed, settleFirstPaint };
}

/**
 * History: the context of the episode the tab opens on (the named one, else the newest open, else
 * the newest): its history, intervals and occurrences. `episode` is the link's `?episode=` at the
 * time the tab opens; a click on another episode is the tab's own three reads.
 */
export function useEpisodeContext(
  missionId: Ref<MissionId>,
  craft: Ref<SpacecraftLocator | null>,
  episode: string | null,
): Readonly<{
  value: ComputedRef<EpisodeContext | null>;
  failed: ComputedRef<boolean>;
  settled: ComputedRef<boolean>;
  seed: EpisodeSeed;
  settleFirstPaint: () => void;
}> {
  const key = computed(() => (craft.value ? { m: missionId.value, sc: craft.value } : null));
  const query = useRemoteQuery(key, (k, signal) =>
    fetchEpisodeContext(k.m, k.sc, { episode }, signal),
  );
  const value = computed(() =>
    query.state.value.status === "ready" ? query.state.value.value : null,
  );
  const failed = computed(() => query.state.value.status === "failed");
  const settled = computed(() => value.value !== null || failed.value);
  const { take, settleFirstPaint } = handOver(
    () => query.state.value,
    () => (query.state.value.status === "ready" ? query.state.value.receivedAt.getTime() : null),
  );
  const section =
    <T>(pick: (c: EpisodeContext) => T | null) =>
    (): Held<T> | null => {
      const ctx = value.value;
      const got = ctx ? pick(ctx) : null;
      return ctx?.episode_id && got !== null ? { key: ctx.episode_id, value: got } : null;
    };
  const seed: EpisodeSeed = {
    history: take(
      "history",
      section((c) => c.trend?.history ?? null),
    ),
    intervals: take(
      "intervals",
      section((c) => c.trend?.intervals ?? null),
    ),
    occurrences: take(
      "occurrences",
      section((c) => c.occurrences),
    ),
  };
  return { value, failed, settled, seed, settleFirstPaint };
}

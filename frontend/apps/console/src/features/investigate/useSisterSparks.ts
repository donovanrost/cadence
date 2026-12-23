import { computed, type Ref } from "vue";
import type { MissionId, PointId, SpacecraftId } from "@/api/index.ts";
import { useRemoteQuery } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import { fetchHistories, type Histories } from "./api.ts";
import { sparkKey, type Take } from "./useAlarmContext.ts";
import { rangeWindow, toSeries } from "./model.ts";
import { sparkPoints } from "./sisters.ts";

/** An 80 px spark needs about this many buckets; the server answers with at most this many. */
const SPARK_POINTS = 24;

/**
 * The sparklines of the sister rows (B4): the point's last 6 h on each sister, in ONE request for all
 * of them (QA-2411; CLAUDE.md UI rule 7), refreshed at most every 30 s while telemetry flows.
 * `points` maps a spacecraft to its polyline, or has no entry while it is loading or has no samples.
 */
export function useSisterSparks(
  missionId: Ref<MissionId>,
  pointId: Ref<PointId | null>,
  spacecraftIds: Ref<readonly SpacecraftId[]>,
  /** The alarm context's first answer, when it drew these very sisters (QA-9401); later reads are HTTP. */
  seed?: Take<Histories>,
) {
  type Key = Readonly<{ m: MissionId; p: PointId; ids: readonly SpacecraftId[] }>;
  const key = computed((): Key | null =>
    pointId.value && spacecraftIds.value.length > 0
      ? { m: missionId.value, p: pointId.value, ids: spacecraftIds.value }
      : null,
  );
  const history = useRemoteQuery(key, async (k, signal) => {
    const held = seed?.(sparkKey(k.p, k.ids));
    if (held) return held;
    const w = rangeWindow("6h", new Date());
    return await fetchHistories(
      k.m,
      k.p,
      k.ids,
      { from: new Date(w.from), to: new Date(w.to) },
      SPARK_POINTS,
      signal,
    );
  });
  useMissionInvalidation(missionId, ["telemetry"], history.refetch, {
    throttleMs: 30_000,
    together: true,
    focus: { spacecraftIds: () => spacecraftIds.value },
  });
  const points = computed(() => {
    const s = history.state.value;
    const out = new Map<SpacecraftId, string>();
    if (s.status !== "ready") return out;
    for (const series of s.value.series) {
      const line = sparkPoints(toSeries(series));
      if (line) out.set(series.spacecraft_id, line);
    }
    return out;
  });
  return { points };
}

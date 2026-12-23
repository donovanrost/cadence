import type { MissionId } from "@/api/index.ts";
import { computed, type Ref } from "vue";
import { useRemoteQuery } from "@/api";
import { fetchPassPage, type Pass } from "@/features/contacts/index.ts";
import { useMissionInvalidation } from "@/live";

/** The most pass resolutions one read lists; the callout says when the day has more (R84). */
export const RESOLUTIONS_LIMIT = 100;

/**
 * U31: the day's passes with an open or acknowledged pass-resolution conflict (DECISIONS #54).
 * The server keeps those passes (`attention=open`, R84), so this reads one page of them, never the
 * day; each row carries its `attention` (null for viewers who can't operate). `total` is the
 * server's count of them, which exceeds `passes` only when the day has more than the limit.
 */
export function usePassResolutions(
  missionId: Readonly<Ref<MissionId>>,
  day: Readonly<Ref<string>>,
) {
  const passes = useRemoteQuery(
    () => ({ m: missionId.value, d: day.value }),
    (k, signal) => {
      const from = new Date(`${k.d}T00:00:00Z`);
      return fetchPassPage(
        k.m,
        {
          from,
          to: new Date(from.getTime() + 86_400_000),
          attention: "open",
          limit: RESOLUTIONS_LIMIT,
        },
        signal,
      );
    },
  );
  useMissionInvalidation(missionId, ["attention", "contacts"], passes.refetch);
  const ready = computed(() =>
    passes.state.value.status === "ready" ? passes.state.value.value : null,
  );
  return {
    passes: computed<Pass[]>(() =>
      ready.value
        ? ready.value.passes
            // U86: a top item this console can't read is still open; the callout counts it.
            .filter((p) => p.attention || p.attention_unshown)
            // U21: acknowledged isn't resolved; it stays, sorted last, soonest AOS first within each.
            .sort(
              (a, b) =>
                Number(a.attention?.state === "acknowledged") -
                  Number(b.attention?.state === "acknowledged") ||
                a.starts_at.localeCompare(b.starts_at),
            )
        : [],
    ),
    /** Every pass resolution of the day, as the server counts them (not only the ones listed). */
    total: computed(() => ready.value?.counts.total ?? 0),
  };
}

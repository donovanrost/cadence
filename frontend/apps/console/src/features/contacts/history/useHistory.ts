import { computed, type Ref } from "vue";
import { useRoute, useRouter } from "vue-router";
import { usePagedQuery, type MissionId, type RemoteState } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import type { Pass, Passes } from "../api/index.ts";
import { isHandStarted } from "../handStarted.ts";
import { fetchHistoryPage, type HistoryKey } from "./api.ts";
import {
  apiHistoryStates,
  isoDay,
  mondayOf,
  parseHistoryQuery,
  weekSpan,
  type HistoryRow,
} from "./history.ts";

/**
 * Contacts › History's URL state and its paged week read (A12, U78, #907): newest first, a page at
 * a time with Load more; the filters go to the server, which buckets every row and counts the whole
 * filtered window. No per-row requests.
 */
export function useHistory(missionId: Ref<MissionId>, now: Ref<Date>) {
  const route = useRoute();
  const router = useRouter();
  const query = computed(() => parseHistoryQuery(route.query, now.value.getTime()));
  const span = computed(() => weekSpan(query.value.week, now.value.getTime()));
  const go = (patch: Record<string, string | undefined>) =>
    router
      .replace({ query: { ...route.query, ...patch } })
      .catch((e: unknown) => console.error("Navigation failed", e));

  // Keyed on the week, not on now: the current week reads to the next Monday (what has started).
  const key = computed((): HistoryKey => {
    const from = Date.parse(`${query.value.week}T00:00:00Z`);
    return {
      missionId: missionId.value,
      from,
      to: from + 7 * 86_400_000,
      spacecraftId: query.value.spacecraftId,
      station: query.value.station,
      states: apiHistoryStates(query.value.states),
    };
  });
  // A week or filter change keeps the rows shown until its first page lands (`pending`).
  const pages = usePagedQuery(key, fetchHistoryPage, (r) => r.id, {
    scopeOf: (k) => k.missionId,
  });
  useMissionInvalidation(missionId, ["contacts"], pages.refetch);

  const value = computed(() =>
    pages.state.value.status === "ready" ? pages.state.value.value : null,
  );
  const rows = computed((): readonly HistoryRow[] => value.value?.items ?? []);
  /** The whole filtered week's counts (the first page's), never the rows loaded so far. */
  const counts = computed(() => value.value?.meta ?? null);

  /** Opening a row from another week (a Timeline link) moves to the week it started in. */
  function weekOf(p: Readonly<{ starts_at: string }>): string {
    return isoDay(mondayOf(Date.parse(p.starts_at)));
  }

  /**
   * The drawer's read (useSelectedPass) takes booked passes only: a hand-started row isn't in it,
   * so selecting one is read on its own and comes back as `handStarted` (fe-ops 57167b5eb).
   */
  const passes = {
    state: computed((): RemoteState<Pick<Passes, "passes" | "unshown">> => {
      const s = pages.state.value;
      if (s.status !== "ready") return s;
      const booked: Pass[] = s.value.items.filter((r): r is HistoryRow & Pass => !isHandStarted(r));
      return { ...s, value: { passes: booked, unshown: [] } };
    }),
    refetch: pages.refetch,
  };

  return { query, span, go, pages, passes, rows, counts, weekOf };
}

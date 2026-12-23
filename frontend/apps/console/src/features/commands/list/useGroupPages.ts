import type { MissionId } from "@/api/index.ts";
import { usePagedQuery, type PageFetcher } from "@/api/index.ts";
import { computed, type Ref } from "vue";
import { useMissionInvalidation } from "@/live/index.ts";
import type { CommandTab, GroupRow, TabCounts } from "../groups/api/index.ts";
import type { CommandFilters } from "./filters.ts";
import { fetchGroupPage } from "../groups/api/index.ts";

type Key = Readonly<{ missionId: MissionId; filters: CommandFilters; tab: CommandTab | null }>;

const fetchPage: PageFetcher<Key, GroupRow, TabCounts | null> = async (key, cursor, signal) => {
  const r = await fetchGroupPage(key.missionId, key.filters, key.tab, cursor, signal);
  if (!r.ok) return r;
  return {
    ok: true,
    value: { items: r.value.groups, next: r.value.nextCursor, meta: r.value.counts },
  };
};

/**
 * The Commands list's pages through usePagedQuery (ux U72): the first on load or a filter change,
 * Load more for the next, and on a live `commanding` change a reload from the first page up to the
 * rows shown, so a row that moved while the list was open comes back by itself. `tab` is the
 * server's filter (null while a search is set: the server's order across every tab); the first
 * page of a tab carries the server's counts for every tab as its `meta`.
 */
export function useGroupPages(
  missionId: Ref<MissionId>,
  filters: Ref<CommandFilters>,
  tab: Ref<CommandTab | null>,
) {
  const key = computed<Key>(() => ({
    missionId: missionId.value,
    filters: filters.value,
    tab: tab.value,
  }));
  const pages = usePagedQuery(key, fetchPage, (group) => group.id);
  useMissionInvalidation(missionId, ["commanding"], pages.refetch);
  return pages;
}

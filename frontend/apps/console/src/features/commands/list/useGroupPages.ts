import type { MissionId } from "@/api/index.ts";
import { usePagedQuery, type PageFetcher } from "@/api/index.ts";
import { computed, type Ref } from "vue";
import { useMissionInvalidation } from "@/live/index.ts";
import type { GroupRow } from "../groups/api/index.ts";
import type { CommandFilters } from "./filters.ts";
import { fetchGroupPage } from "../groups/api/index.ts";

type Key = Readonly<{ missionId: MissionId; filters: CommandFilters }>;

const fetchPage: PageFetcher<Key, GroupRow, undefined> = async (key, cursor, signal) => {
  const r = await fetchGroupPage(key.missionId, key.filters, cursor, signal);
  if (!r.ok) return r;
  return {
    ok: true,
    value: { items: r.value.value.groups, next: r.value.nextCursor, meta: undefined },
  };
};

/**
 * The Commands list's pages through usePagedQuery (ux U72): the first on load or a filter change,
 * Load more for the next, and on a live `commanding` change a reload from the first page up to the
 * rows shown, so a row that moved while the list was open comes back by itself.
 */
export function useGroupPages(missionId: Ref<MissionId>, filters: Ref<CommandFilters>) {
  const key = computed<Key>(() => ({ missionId: missionId.value, filters: filters.value }));
  const pages = usePagedQuery(key, fetchPage, (group) => group.id);
  useMissionInvalidation(missionId, ["commanding"], pages.refetch);
  return pages;
}

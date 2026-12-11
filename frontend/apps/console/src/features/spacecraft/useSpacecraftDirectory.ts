import type { MissionId } from "@/api/index.ts";
import { computed, ref, watch, type Ref } from "vue";
import { useDebounce } from "@/debounce.ts";
import { usePagedQuery } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import { fetchDirectoryPage, type DirectoryMeta, type SpacecraftRow } from "./api/index.ts";

/** Typing settles this long before the filter asks the server. */
const DEBOUNCE_MS = 250;

/**
 * The Setup directory a page at a time (#796): the first page when the mission or the filter
 * changes, `more()` for the next, and a reload up to the rows shown on a live `spacecraft`
 * change. The filter runs on the server (`q`), debounced; the summary is the whole mission's, from
 * the server, whatever the filter.
 */
export function useSpacecraftDirectory(missionId: Ref<MissionId>, query: Ref<string>) {
  const settled = ref(query.value.trim());
  const debounce = useDebounce(DEBOUNCE_MS);
  watch(query, (value) => debounce.run(() => (settled.value = value.trim())));

  const key = computed(() => ({ missionId: missionId.value, query: settled.value }));
  const paged = usePagedQuery<
    Readonly<{ missionId: MissionId; query: string }>,
    SpacecraftRow,
    DirectoryMeta
  >(key, fetchDirectoryPage, (row) => row.id);
  useMissionInvalidation(missionId, ["spacecraft"], paged.refetch);
  return { ...paged, settledQuery: settled };
}

export type SpacecraftDirectoryPages = ReturnType<typeof useSpacecraftDirectory>;

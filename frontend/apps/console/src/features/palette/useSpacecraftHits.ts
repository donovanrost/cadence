import type { MissionId } from "@/api/index.ts";
import { computed, ref, watch, type Ref } from "vue";
import { useDebounce } from "@/debounce.ts";
import { useRemoteQuery, type RemoteState } from "@/api/index.ts";
import {
  fetchSpacecraftSearch,
  type SpacecraftName,
  type SpacecraftSearchPage,
} from "@/features/fleet/index.ts";

/**
 * The spacecraft a palette's text names, from the mission's name search (R50c): name contains the text,
 * or the SCID starts with it, 20 at most, never the fleet. Typing settles for `debounceMs` before the
 * server is asked, the previous call is aborted, and the last rows stay while the next read is out
 * (Palette.md: no flicker). `text` is what to search for; blank asks nothing.
 */
export function useSpacecraftHits(
  missionId: Ref<MissionId | null>,
  text: Ref<string>,
  debounceMs: number,
): Readonly<{
  rows: Ref<readonly SpacecraftName[]>;
  /** True from a keystroke that will ask the server until its answer. */
  pending: Ref<boolean>;
  state: Ref<RemoteState<SpacecraftSearchPage>>;
  retry: () => void;
}> {
  const settled = ref("");
  const waiting = ref(false);
  const debounce = useDebounce(debounceMs);
  watch(
    text,
    (next) => {
      const q = next.trim();
      waiting.value = q !== "";
      debounce.run(() => {
        waiting.value = false;
        settled.value = q;
      });
    },
    { immediate: true },
  );
  const key = computed(() =>
    missionId.value === null || settled.value === ""
      ? null
      : { m: missionId.value, q: settled.value },
  );
  const read = useRemoteQuery(key, (k, signal) => fetchSpacecraftSearch(k.m, k.q, signal));
  let last: readonly SpacecraftName[] = [];
  const rows = computed(() => {
    const s = read.state.value;
    if (key.value === null) return (last = []);
    if (s.status === "ready") return (last = s.value.rows);
    return s.status === "loading" ? last : (last = []);
  });
  return {
    rows,
    pending: computed(
      () => waiting.value || (key.value !== null && read.state.value.status === "loading"),
    ),
    state: read.state,
    retry: read.refetch,
  };
}

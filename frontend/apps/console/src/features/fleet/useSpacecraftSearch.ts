import { computed, onScopeDispose, ref, shallowRef, watch, type Ref } from "vue";
import {
  useRemoteQuery,
  type MissionId,
  type RemoteState,
  type SpacecraftId,
} from "@/api/index.ts";
import { craftLabel, type ApComboboxOption } from "@/ui";
import { fetchSpacecraftSearch, type SpacecraftName, type SpacecraftSearchPage } from "./api.ts";

/** How long typing pauses before the search is sent. */
export const SEARCH_DEBOUNCE_MS = 200;

type Fetcher = typeof fetchSpacecraftSearch;
type Found = SpacecraftSearchPage;

export type SpacecraftSearch = Readonly<{
  /** The rows behind `options`, for a caller that needs the SCID of the pick. */
  rows: Readonly<Ref<readonly SpacecraftName[]>>;
  /** The rows of the latest answer, labelled `Name · SCID n`. The old rows stay while a read runs or fails. */
  options: Readonly<Ref<readonly ApComboboxOption<SpacecraftId>[]>>;
  /** How many spacecraft match in all (the picker says "20 of 312"). */
  matched: Readonly<Ref<number | undefined>>;
  /** For `ApCombobox`: a failed or stale read is `failed`, with Retry. */
  status: Readonly<Ref<"idle" | "loading" | "failed">>;
  state: Readonly<Ref<RemoteState<Found>>>;
  retry: () => void;
}>;

/**
 * The search behind a spacecraft `ApCombobox`: `query` is the text it emitted. Typing is debounced,
 * the previous call is aborted, and the first read (an empty query: the first 20 by name) goes at
 * once. `missionId: null` pauses.
 */
export function useSpacecraftSearch(
  missionId: Readonly<Ref<MissionId | null>>,
  query: Readonly<Ref<string>>,
  fetcher: Fetcher = fetchSpacecraftSearch,
): SpacecraftSearch {
  const settled = ref(query.value.trim());
  let timer: ReturnType<typeof setTimeout> | null = null;
  watch(query, (text) => {
    if (timer !== null) clearTimeout(timer);
    timer = setTimeout(() => {
      timer = null;
      settled.value = text.trim();
    }, SEARCH_DEBOUNCE_MS);
  });
  onScopeDispose(() => {
    if (timer !== null) clearTimeout(timer);
  });

  const key = computed(() =>
    missionId.value === null ? null : { missionId: missionId.value, q: settled.value },
  );
  const { state, refetch } = useRemoteQuery(key, (k, signal) => fetcher(k.missionId, k.q, signal));

  // The last good answer stays on screen while the next read runs or fails; a mission change drops it.
  const last = shallowRef<{ mission: MissionId; found: Found } | null>(null);
  watch(
    state,
    (next) => {
      if (next.status === "ready" && missionId.value !== null)
        last.value = { mission: missionId.value, found: next.value };
    },
    { immediate: true },
  );
  const found = computed(() => {
    const current = last.value;
    return current !== null && current.mission === missionId.value ? current.found : null;
  });
  const options = computed(() =>
    (found.value?.rows ?? []).map((row) => ({
      value: row.id,
      label: craftLabel({ name: row.name, scid: row.scid }),
    })),
  );
  const status = computed<"idle" | "loading" | "failed">(() => {
    const current = state.value;
    if (current.status === "loading") return "loading";
    if (current.status === "failed" || current.stale !== undefined) return "failed";
    return "idle";
  });

  return {
    rows: computed(() => found.value?.rows ?? []),
    options,
    matched: computed(() => found.value?.matched),
    status,
    state,
    retry: refetch,
  };
}

import {
  computed,
  onScopeDispose,
  shallowRef,
  toValue,
  watch,
  type MaybeRefOrGetter,
  type Ref,
} from "vue";
import type { ApiError, MissionId, RemoteState, SpacecraftId } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import { NAMES_CHUNK, fetchSpacecraftNames, type SpacecraftName } from "./api.ts";

type Fetcher = typeof fetchSpacecraftNames;
type Names = ReadonlyMap<string, SpacecraftName>;

type MissionNames = { names: Map<string, SpacecraftName>; asked: Set<string> };
/** One mission's names at a time: a name under another mission is a wrong name (R50 risk 6). */
const cache = new Map<MissionId, MissionNames>();

function cacheFor(missionId: MissionId): MissionNames {
  for (const other of cache.keys()) if (other !== missionId) cache.delete(other);
  const held = cache.get(missionId) ?? { names: new Map(), asked: new Set() };
  cache.set(missionId, held);
  return held;
}

/** Drops every cached name (tests; a sign-out). */
export function clearSpacecraftNames(): void {
  cache.clear();
}

export type SpacecraftNames = Readonly<{
  /** The craft's name and SCID, or null while it is not read yet (or the server does not know it). */
  nameOf: (id: string) => SpacecraftName | null;
  /** Ready when every id is answered; `stale` after a failed re-read; `failed` with nothing to show. */
  state: Readonly<Ref<RemoteState<Names>>>;
  retry: () => void;
}>;

/**
 * Names for the ids a screen holds: deduped, asked in chunks of `NAMES_CHUNK` in parallel, cached
 * per mission, and never asked twice (an id the server does not know stays absent). It makes no
 * request when every id is cached, and never one per spacecraft (CLAUDE.md UI rule 7). A
 * `spacecraft` invalidation drops the mission's cache and asks again for the ids it holds.
 */
export function useSpacecraftNames(
  missionId: Readonly<Ref<MissionId | null>>,
  ids: MaybeRefOrGetter<Iterable<SpacecraftId>>,
  fetcher: Fetcher = fetchSpacecraftNames,
): SpacecraftNames {
  const state = shallowRef<RemoteState<Names>>({ status: "loading" });
  /** Bumps when the cache changes, so `nameOf` readers re-run. */
  const version = shallowRef(0);
  const epoch = shallowRef(0);
  let generation = 0;
  let controller: AbortController | null = null;

  const wanted = computed(() => [...new Set(toValue(ids))].sort());
  const snapshot = (mission: MissionId, held: readonly SpacecraftId[]): Names => {
    const names = cacheFor(mission).names;
    const found = new Map<string, SpacecraftName>();
    for (const id of held) {
      const row = names.get(id);
      if (row !== undefined) found.set(id, row);
    }
    return found;
  };

  async function load(mission: MissionId, held: readonly SpacecraftId[]) {
    controller?.abort();
    const mine = new AbortController();
    controller = mine;
    const id = ++generation;
    const entry = cacheFor(mission);
    const need = held.filter((one) => !entry.asked.has(one));
    if (need.length === 0) {
      state.value = { status: "ready", value: snapshot(mission, held), receivedAt: new Date() };
      return;
    }
    const before = state.value;
    if (before.status !== "ready") state.value = { status: "loading" };
    const chunks: SpacecraftId[][] = [];
    for (let at = 0; at < need.length; at += NAMES_CHUNK)
      chunks.push(need.slice(at, at + NAMES_CHUNK));
    const answers = await Promise.all(
      chunks.map(async (chunk) => ({
        chunk,
        result: await fetcher(mission, { ids: chunk }, mine.signal).catch(
          (error: unknown): { ok: false; error: ApiError } => ({
            ok: false,
            error: {
              kind: "unavailable",
              status: 0,
              message: error instanceof Error ? error.message : "Request failed",
            },
          }),
        ),
      })),
    );
    if (id !== generation) return;
    let failure: ApiError | null = null;
    for (const { chunk, result } of answers) {
      if (!result.ok) {
        failure ??= result.error;
        continue;
      }
      for (const row of result.value) entry.names.set(row.id, row);
      for (const asked of chunk) entry.asked.add(asked);
    }
    version.value += 1;
    if (failure === null) {
      state.value = { status: "ready", value: snapshot(mission, held), receivedAt: new Date() };
    } else if (before.status === "ready") {
      state.value = {
        ...before,
        stale: { reason: "refresh_failed", error: failure, at: new Date() },
      };
    } else {
      state.value = { status: "failed", error: failure };
    }
  }

  watch(
    [missionId, wanted, epoch],
    ([mission, held]) => {
      if (mission === null) {
        controller?.abort();
        generation += 1;
        state.value = { status: "loading" };
        return;
      }
      void load(mission, held);
    },
    { immediate: true },
  );
  useMissionInvalidation(missionId, ["spacecraft"], () => {
    if (missionId.value === null) return;
    const entry = cacheFor(missionId.value);
    entry.names.clear();
    entry.asked.clear();
    epoch.value += 1;
  });
  onScopeDispose(() => {
    generation += 1;
    controller?.abort();
  });

  return {
    nameOf: (id) => {
      void version.value;
      const mission = missionId.value;
      return mission === null ? null : (cacheFor(mission).names.get(id) ?? null);
    },
    state,
    retry: () => {
      epoch.value += 1;
    },
  };
}

import {
  computed,
  onScopeDispose,
  shallowRef,
  toValue,
  watch,
  type MaybeRefOrGetter,
  type Ref,
} from "vue";
import type { ApiError, MissionId, RemoteState, Scid } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import { NAMES_CHUNK, fetchSpacecraftNames, type SpacecraftName } from "./api.ts";

type Rows = readonly SpacecraftName[];

/**
 * The spacecraft a URL names by SCID (`?scids=`, bookmarks): `names?scids=` in chunks of
 * `NAMES_CHUNK`, only for the SCIDs not read yet, so adding one asks for one. A SCID the mission does
 * not hold is asked once and stays absent. The rows held stay while a new SCID is read (a plot does
 * not blink); a `spacecraft` invalidation asks again. Never the fleet.
 */
export function useSpacecraftByScids(
  missionId: Readonly<Ref<MissionId | null>>,
  scids: MaybeRefOrGetter<readonly Scid[]>,
): Readonly<{
  rows: Readonly<Ref<Rows>>;
  state: Readonly<Ref<RemoteState<Rows>>>;
  retry: () => void;
}> {
  const held = shallowRef<{ mission: MissionId | null; rows: Map<Scid, SpacecraftName> }>({
    mission: null,
    rows: new Map(),
  });
  const state = shallowRef<RemoteState<Rows>>({
    status: "ready",
    value: [],
    receivedAt: new Date(),
  });
  let asked = new Set<Scid>();
  const epoch = shallowRef(0);
  let generation = 0;
  let controller: AbortController | null = null;
  const wanted = computed(() => [...new Set(toValue(scids))].sort((a, b) => a - b));

  async function load(mission: MissionId, want: readonly Scid[], again: boolean) {
    if (held.value.mission !== mission) {
      held.value = { mission, rows: new Map() };
      asked = new Set();
    }
    if (again) asked = new Set();
    const need = want.filter((scid) => !asked.has(scid));
    const answer = () => want.flatMap((scid) => held.value.rows.get(scid) ?? []);
    if (need.length === 0) {
      state.value = { status: "ready", value: answer(), receivedAt: new Date() };
      return;
    }
    controller?.abort();
    const mine = new AbortController();
    controller = mine;
    const id = ++generation;
    const before = state.value;
    if (before.status !== "ready" || before.stale !== undefined)
      state.value = { status: "loading" };
    const chunks: Scid[][] = [];
    for (let at = 0; at < need.length; at += NAMES_CHUNK)
      chunks.push(need.slice(at, at + NAMES_CHUNK));
    const answers = await Promise.all(
      chunks.map(async (chunk) => ({
        chunk,
        result: await fetchSpacecraftNames(mission, { scids: chunk }, mine.signal).catch(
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
    const rows = new Map(held.value.rows);
    for (const { chunk, result } of answers) {
      if (!result.ok) {
        failure ??= result.error;
        continue;
      }
      for (const row of result.value) rows.set(row.scid, row);
      for (const scid of chunk) asked.add(scid);
    }
    held.value = { mission, rows };
    if (failure === null)
      state.value = { status: "ready", value: answer(), receivedAt: new Date() };
    else if (before.status === "ready")
      state.value = {
        ...before,
        stale: { reason: "refresh_failed", error: failure, at: new Date() },
      };
    else state.value = { status: "failed", error: failure };
  }

  watch(
    [missionId, wanted, epoch],
    ([mission, want], previous) => {
      if (mission === null) {
        controller?.abort();
        generation += 1;
        return;
      }
      void load(mission, want, previous !== undefined && previous[2] !== epoch.value);
    },
    { immediate: true },
  );
  useMissionInvalidation(missionId, ["spacecraft"], () => {
    epoch.value += 1;
  });
  onScopeDispose(() => {
    generation += 1;
    controller?.abort();
  });
  return {
    rows: computed(() => (state.value.status === "ready" ? state.value.value : [])),
    state,
    retry: () => {
      epoch.value += 1;
    },
  };
}

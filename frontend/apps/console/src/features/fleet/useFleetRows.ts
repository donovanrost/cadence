import {
  computed,
  onScopeDispose,
  shallowRef,
  toValue,
  watch,
  type MaybeRefOrGetter,
  type Ref,
} from "vue";
import type { ApiError, MissionId, RemoteState } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import { NAMES_CHUNK, fetchFleetPage, type FleetSpacecraft } from "./api.ts";
import { FLEET_TELEMETRY_GAP_MS, throttle } from "./useFleetRoster.ts";

type Rows = ReadonlyMap<string, FleetSpacecraft>;

export type FleetRows = Readonly<{
  /** The fleet row of an id the screen asked for, or null while it is not read (or not in the mission). */
  rowOf: (id: string) => FleetSpacecraft | null;
  state: Readonly<Ref<RemoteState<Rows>>>;
  retry: () => void;
}>;

/**
 * Fleet rows (name, SCID, plane, contact) for the spacecraft a list holds, by id: `GET /fleet?ids=`
 * in chunks of `NAMES_CHUNK`, in parallel, only for the ids not read yet (a longer list asks for the
 * new ones). Never the fleet and never a request per spacecraft (CLAUDE.md UI rule 7). Rows are read
 * again, all held ids at once, on a hint that a spacecraft or its limits changed (at most every
 * 10 s). For a list that needs identity only, `useSpacecraftNames` is the lighter read.
 */
export function useFleetRows(
  missionId: Readonly<Ref<MissionId | null>>,
  ids: MaybeRefOrGetter<Iterable<string>>,
): FleetRows {
  const state = shallowRef<RemoteState<Rows>>({ status: "loading" });
  const held = shallowRef<{ mission: MissionId | null; rows: Map<string, FleetSpacecraft> }>({
    mission: null,
    rows: new Map(),
  });
  /** Ids already asked (an id the server does not hold is asked once). */
  let asked = new Set<string>();
  const epoch = shallowRef(0);
  let generation = 0;
  let controller: AbortController | null = null;
  const wanted = computed(() => [...new Set(toValue(ids))].sort());

  async function load(mission: MissionId, want: readonly string[], refresh: boolean) {
    if (held.value.mission !== mission) {
      held.value = { mission, rows: new Map() };
      asked = new Set();
      state.value = { status: "loading" };
    }
    if (refresh) asked = new Set();
    const need = want.filter((id) => !asked.has(id));
    if (need.length === 0) {
      if (state.value.status !== "ready")
        state.value = { status: "ready", value: held.value.rows, receivedAt: new Date() };
      return;
    }
    controller?.abort();
    const mine = new AbortController();
    controller = mine;
    const id = ++generation;
    const before = state.value;
    // New ids wait for their rows (a name never guesses); a refresh of held ones keeps showing them.
    if (!refresh || before.status !== "ready") state.value = { status: "loading" };
    const chunks: string[][] = [];
    for (let at = 0; at < need.length; at += NAMES_CHUNK)
      chunks.push(need.slice(at, at + NAMES_CHUNK));
    const answers = await Promise.all(
      chunks.map(async (chunk) => ({
        chunk,
        result: await fetchFleetPage(
          mission,
          { ids: chunk },
          { limit: NAMES_CHUNK, signal: mine.signal },
        ).catch((error: unknown): { ok: false; error: ApiError } => ({
          ok: false,
          error: {
            kind: "unavailable",
            status: 0,
            message: error instanceof Error ? error.message : "Request failed",
          },
        })),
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
      for (const row of result.value.spacecraft) rows.set(row.id, row);
      for (const one of chunk) asked.add(one);
    }
    held.value = { mission, rows };
    if (failure === null) state.value = { status: "ready", value: rows, receivedAt: new Date() };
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
        state.value = { status: "loading" };
        return;
      }
      void load(mission, want, previous !== undefined && previous[2] !== epoch.value);
    },
    { immediate: true },
  );
  const refresh = throttle(() => (epoch.value += 1), FLEET_TELEMETRY_GAP_MS);
  useMissionInvalidation(missionId, ["spacecraft", "limits"], refresh.call, {
    focus: { spacecraftIds: () => [...held.value.rows.keys()] },
  });
  onScopeDispose(() => {
    refresh.cancel();
    generation += 1;
    controller?.abort();
  });
  return {
    rowOf: (id) => {
      void state.value;
      return held.value.rows.get(id) ?? null;
    },
    state,
    retry: () => {
      epoch.value += 1;
    },
  };
}

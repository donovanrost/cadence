import { computed, ref, watch, type Ref } from "vue";
import { useRemoteQuery, type MissionId } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import {
  FLEET_REFETCH_GAP_MS,
  fetchTargetIds,
  throttle,
  useFleetRows,
  useFleetLayout,
  useFleetPlanes,
  type FleetSpacecraft,
} from "@/features/fleet/index.ts";
import { fetchProfiles } from "@/features/profiles/index.ts";
import { hasChips, type TargetQuery } from "./targets.ts";

/**
 * Compose's targets, resolved by the server (R50c, design row 10): the chips (plane, profile, state)
 * are `GET /fleet/ids` (worst first, at most 2,000), the explicit spacecraft are added to them, and
 * the rows behind the ids (name, SCID, contact) come by id, a page at a time. The whole fleet is never
 * read. The query stays live until release (Command.md C1): a spacecraft that was a target and left it
 * is offered back with Keep / Drop. The target matrix (R66) is the compact layout of the fleet, read when
 * it is first opened; clicking a cell adds or removes that spacecraft, and a plane's label picks the
 * plane chip, which `GET /fleet/ids` resolves like the selects do.
 */
export function useComposeTargets(missionId: Ref<MissionId>, query: Ref<TargetQuery>) {
  const chips = computed(() =>
    hasChips(query.value)
      ? {
          missionId: missionId.value,
          plane: query.value.plane,
          profile: query.value.profile,
          states: query.value.states,
        }
      : null,
  );
  const chipIds = useRemoteQuery(chips, (k, signal) =>
    fetchTargetIds(k.missionId, { plane: k.plane, profile: k.profile, states: k.states }, signal),
  );
  const refresh = throttle(chipIds.refetch, FLEET_REFETCH_GAP_MS);
  useMissionInvalidation(missionId, ["alarms", "limits", "spacecraft"], refresh.call);

  const matchedIds = computed<readonly string[]>(() => {
    const read = chipIds.state.value;
    return chips.value !== null && read.status === "ready" ? read.value.ids : [];
  });
  /** More spacecraft match the chips than a request may name: narrow the query. */
  const truncated = computed(() => {
    const read = chipIds.state.value;
    return chips.value !== null && read.status === "ready" && read.value.truncated;
  });
  const targetIds = computed(() => [...new Set([...matchedIds.value, ...query.value.explicit])]);
  /** What the target matrix fills: the ids the chips name and the explicit ones (not the rows behind them). */
  const targetIdSet = computed<ReadonlySet<string>>(() => new Set(targetIds.value));
  /** The matrix reads the layout once the operator opens it (R66), never at mount. */
  const matrixWanted = ref(false);
  const layout = useFleetLayout(missionId, matrixWanted);

  /** Spacecraft that were targets under this query: asked for too, so their state stays current. */
  const seen = ref<ReadonlySet<string>>(new Set());
  const dropped = ref<ReadonlySet<string>>(new Set());
  const rows = useFleetRows(missionId, () => [...targetIds.value, ...seen.value]);
  const chipsLoading = computed(
    () => chips.value !== null && chipIds.state.value.status === "loading",
  );
  const settled = computed(
    () =>
      !chipsLoading.value &&
      rows.state.value.status === "ready" &&
      targetIds.value.every((id) => rows.rowOf(id) !== null),
  );
  const targets = computed<readonly FleetSpacecraft[]>(() =>
    settled.value && !truncated.value ? targetIds.value.flatMap((id) => rows.rowOf(id) ?? []) : [],
  );
  watch(
    [query, targetIds, settled],
    ([q, ids, ready], before) => {
      if (!ready) return;
      if (!before || before[0] !== q) {
        seen.value = new Set(ids);
        dropped.value = new Set();
      } else seen.value = new Set([...seen.value, ...ids]);
    },
    { immediate: true },
  );
  const left = computed<readonly FleetSpacecraft[]>(() => {
    const now = new Set(targetIds.value);
    return [...seen.value].flatMap((id) =>
      now.has(id) || dropped.value.has(id) ? [] : (rows.rowOf(id) ?? []),
    );
  });

  /** The planes and the envelope (telemetry) of the mission: one row asked for. */
  const envelope = useFleetPlanes(missionId);
  const profiles = useRemoteQuery(missionId, (id, signal) => fetchProfiles(id, signal));

  /** What the panel waits on: the chips, the rows behind the ids, or the envelope. */
  const state = computed(() => {
    const failed = [chipIds.state.value, rows.state.value, envelope.state.value].find(
      (s) => s.status === "failed",
    );
    if (failed?.status === "failed") return failed;
    return envelope.state.value;
  });
  function retry() {
    envelope.refetch();
    chipIds.refetch();
    rows.retry();
  }
  return {
    targets,
    targetIdSet,
    layout: layout.state,
    wantMatrix: () => {
      matrixWanted.value = true;
    },
    retryMatrix: layout.refetch,
    rowOf: rows.rowOf,
    truncated,
    settled,
    state,
    retry,
    planes: envelope.planes,
    profiles: computed(() =>
      profiles.state.value.status === "ready"
        ? profiles.state.value.value.map((p) => ({ id: p.id, name: p.name }))
        : [],
    ),
    left,
    dropLeft: () => {
      dropped.value = new Set([...dropped.value, ...left.value.map((sc) => sc.id)]);
    },
    telemetry: computed(() =>
      envelope.state.value.status === "ready" ? envelope.state.value.value.telemetry : undefined,
    ),
  };
}

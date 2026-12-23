import type { MissionId } from "@/api/index.ts";
import { computed, type Ref } from "vue";
import { useRemoteQuery } from "@/api";
import { fetchPasses } from "@/features/contacts/index.ts";
import type { PlanDetail, Repair } from "@/features/scheduling/index.ts";
import { impactOf, lostStates } from "./impact.ts";

/**
 * The live plan's lost bookings, shared by A Impact and Propose. The server keeps only the passes
 * in a lost state over the plan window (`states`, R84), so the read follows the lost bookings, not
 * the window. The proposal's `diff.covered` are the ids of the separate bookings a proposal says cover a lost one
 * (C · Changes names them), read by id, none without one.
 */
export function useLostBookings(
  missionId: Readonly<Ref<MissionId>>,
  live: Readonly<Ref<PlanDetail | null>>,
  proposal: Readonly<Ref<Pick<Repair, "diff"> | null>>,
) {
  // A typed key of plain values: useRemoteQuery compares keys structurally (§12 A4), so a
  // refetched plan (a new object) with the same window doesn't reload the passes read.
  const key = computed(() => {
    const w = live.value?.window;
    return w?.from && w.to ? { m: missionId.value, from: w.from, to: w.to } : null;
  });
  const passes = useRemoteQuery(key, (k, signal) =>
    fetchPasses(k.m, { from: new Date(k.from), to: new Date(k.to), states: lostStates }, signal),
  );
  const coveringKey = computed(() => {
    const w = key.value;
    const ids = [...new Set(proposal.value?.diff?.covered.map((c) => c.covered_by))]
      .sort()
      .slice(0, 100);
    return w && ids.length > 0 ? { ...w, ids } : null;
  });
  const coveringPasses = useRemoteQuery(coveringKey, (k, signal) =>
    fetchPasses(k.m, { from: new Date(k.from), to: new Date(k.to), ids: k.ids }, signal),
  );
  const impact = computed(() => {
    const s = passes.state.value;
    return s.status === "ready" && live.value ? impactOf(s.value.passes, live.value) : null;
  });
  return {
    state: passes.state,
    refetch: passes.refetch,
    impact,
    /** The separate bookings that cover a lost one, by id (C · Changes names them). */
    passes: computed(() =>
      coveringPasses.state.value.status === "ready" ? coveringPasses.state.value.value.passes : [],
    ),
    hasWindow: computed(() => key.value !== null),
  };
}

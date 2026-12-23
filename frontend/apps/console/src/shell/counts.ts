import type { MissionId } from "@/api/index.ts";
import { computed, type Ref } from "vue";
import { useRemoteQuery } from "@/api";
import { useMissionInvalidation } from "@/live";
import { fetchCounts, type OpsCounts } from "./api.ts";
export type RuntimeStatus = NonNullable<OpsCounts["runtime"]>;
export type FleetPostureCounts = NonNullable<OpsCounts["posture"]>;

const GAP_MS = 5_000;
/** Telemetry hints only move the posture's freshness (stale), so they refetch at most this often (api ops.md). */
const TELEMETRY_GAP_MS = 10_000;

/**
 * Shell counts (Ops rail, on-call tabs, runtime status). Refetches on alarms/attention/commanding/
 * spacecraft/configuration invalidations,
 * at most every 5 s with one trailing refetch. `counts` is null until the first read lands.
 */
export function useOpsCounts(missionId: Readonly<Ref<MissionId | null>>) {
  const query = useRemoteQuery(missionId, fetchCounts);
  // `configuration`: an applied change set moves the runtime generation (CONVERGING, fe-setup).
  // `limits`: installing or removing ground limits changes the posture (api-ops 64b16a90e).
  // On the screen's tick (QA-12501): a craft in contact does not make this a read of its own.
  useMissionInvalidation(
    missionId,
    ["alarms", "attention", "commanding", "spacecraft", "configuration", "limits"],
    query.refetch,
    { together: true, throttleMs: GAP_MS },
  );
  // Telemetry hints arrive every 500 ms under live feeds; staleness only needs ~10 s.
  useMissionInvalidation(missionId, ["telemetry"], query.refetch, {
    together: true,
    throttleMs: TELEMETRY_GAP_MS,
  });
  const counts = computed(() =>
    query.state.value.status === "ready" ? query.state.value.value : null,
  );
  return { counts };
}

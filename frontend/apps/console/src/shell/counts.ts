import type { MissionId } from "@/api/index.ts";
import { computed, onScopeDispose, type Ref } from "vue";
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
  let last = 0;
  let timer: ReturnType<typeof setTimeout> | null = null;
  const refetch = () => {
    if (timer !== null) return;
    const wait = Math.max(0, last + GAP_MS - Date.now());
    timer = setTimeout(() => {
      timer = null;
      last = Date.now();
      query.refetch();
    }, wait);
  };
  // `configuration`: an applied change set moves the runtime generation (CONVERGING, fe-setup).
  // `limits`: installing or removing ground limits changes the posture (api-ops 64b16a90e).
  useMissionInvalidation(
    missionId,
    ["alarms", "attention", "commanding", "spacecraft", "configuration", "limits"],
    refetch,
  );
  // Telemetry hints arrive every 500 ms under live feeds; staleness only needs ~10 s.
  let lastTelemetry = 0;
  useMissionInvalidation(missionId, ["telemetry"], () => {
    if (Date.now() - lastTelemetry < TELEMETRY_GAP_MS) return;
    lastTelemetry = Date.now();
    refetch();
  });
  onScopeDispose(() => {
    if (timer !== null) clearTimeout(timer);
  });
  const counts = computed(() =>
    query.state.value.status === "ready" ? query.state.value.value : null,
  );
  return { counts };
}

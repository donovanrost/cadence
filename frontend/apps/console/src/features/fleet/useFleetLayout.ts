import { computed, onScopeDispose, type Ref } from "vue";
import { useRemoteQuery, type MissionId, type RemoteState } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import { fetchFleetLayout, type FleetLayout } from "./api.ts";
import { FLEET_REFETCH_GAP_MS, throttle } from "./useFleetRoster.ts";

/**
 * The compact layout of the fleet (`GET /fleet/layout`) for a screen that draws the matrix but does
 * not follow the fleet live: Compose's target matrix (R66). Read when `enabled` is first true (a panel
 * that is closed asks nothing), and again, at most every `FLEET_REFETCH_GAP_MS`, on a hint that a
 * spacecraft changed while it is enabled. No push: the selection matrix shows no state. Fleet and Now
 * read the layout through `useFleetRoster`, which patches it from the push.
 */
export function useFleetLayout(
  missionId: Readonly<Ref<MissionId | null>>,
  enabled: Readonly<Ref<boolean>>,
): Readonly<{ state: Readonly<Ref<RemoteState<FleetLayout>>>; refetch: () => void }> {
  const read = useRemoteQuery(
    computed(() => (enabled.value ? missionId.value : null)),
    (id, signal) => fetchFleetLayout(id, signal),
  );
  const again = throttle(read.refetch, FLEET_REFETCH_GAP_MS);
  useMissionInvalidation(missionId, ["spacecraft"], () => {
    if (enabled.value) again.call();
  });
  onScopeDispose(again.cancel);
  return { state: read.state, refetch: read.refetch };
}

import { computed, type Ref } from "vue";
import { useRemoteQuery, type MissionId, type RemoteState } from "@/api/index.ts";
import { fetchFleetPage, type FleetPage } from "./api.ts";

/**
 * The planes the fleet flies, and whether telemetry history answered, from the envelope of the fleet
 * read with one row asked for (R50a: `planes`, an aggregate whose size does not grow with the fleet).
 * For a screen that offers "plane N" as a choice without drawing the fleet.
 */
export function useFleetPlanes(missionId: Readonly<Ref<MissionId | null>>): Readonly<{
  state: Readonly<Ref<RemoteState<FleetPage>>>;
  planes: Readonly<Ref<readonly number[]>>;
  refetch: () => void;
}> {
  const read = useRemoteQuery(missionId, (id, signal) =>
    fetchFleetPage(id, {}, { limit: 1, signal }),
  );
  return {
    state: read.state,
    planes: computed(() =>
      read.state.value.status === "ready" ? read.state.value.value.planes : [],
    ),
    refetch: read.refetch,
  };
}

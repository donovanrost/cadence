import {
  computed,
  effectScope,
  onScopeDispose,
  type ComputedRef,
  type EffectScope,
  type ShallowRef,
} from "vue";
import { useRemoteQuery, type MissionId, type RemoteState } from "@/api/index.ts";
import { useConnection, useMissionInvalidation } from "@/live/index.ts";
import { fetchOpenRefusals, type OpenRefusals } from "./api.ts";

/**
 * realtime.md (#1238): a refusal written publishes `protocol_anomalies`; one closing is the craft's
 * telemetry arriving, which fires about every 500 ms on a live feed, so that refetch is throttled.
 */
export const TELEMETRY_REFETCH_MS = 15_000;

type Shared = {
  scope: EffectScope;
  users: number;
  state: Readonly<ShallowRef<RemoteState<OpenRefusals>>>;
  refetch: () => void;
};
const shared = new Map<string, Shared>();

/**
 * The relay refusals open now (#1211), one read per mission shared by Now's callout and every
 * Investigate panel showing (console's note), refetched on `protocol_anomalies` and (throttled)
 * `telemetry`. The query lives in a detached scope disposed with its last user (useConfigState's
 * pattern).
 * `offline`: the live connection is down, so what's shown is as of the last read, never nominal.
 */
export function useOpenRefusals(missionId: MissionId): {
  state: Readonly<ShallowRef<RemoteState<OpenRefusals>>>;
  refetch: () => void;
  offline: ComputedRef<boolean>;
} {
  let entry = shared.get(missionId);
  if (!entry) {
    const scope = effectScope(true);
    const created = scope.run(() => {
      const query = useRemoteQuery(() => missionId, fetchOpenRefusals);
      const id = computed(() => missionId);
      useMissionInvalidation(id, ["protocol_anomalies"], query.refetch, { together: true });
      useMissionInvalidation(id, ["telemetry"], query.refetch, {
        throttleMs: TELEMETRY_REFETCH_MS,
        together: true,
      });
      return query;
    });
    if (!created) throw new Error("open refusals scope did not run");
    entry = { scope, users: 0, state: created.state, refetch: created.refetch };
    shared.set(missionId, entry);
  }
  const current = entry;
  current.users += 1;
  onScopeDispose(() => {
    current.users -= 1;
    if (current.users === 0) {
      current.scope.stop();
      shared.delete(missionId);
    }
  });
  const connection = useConnection();
  return {
    state: current.state,
    refetch: current.refetch,
    offline: computed(() => connection.value !== "live"),
  };
}

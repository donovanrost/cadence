import { computed, onScopeDispose, shallowRef, watch, type Ref } from "vue";
import { useRemoteQuery, type MissionId, type RemoteState, type Scid } from "@/api/index.ts";
import { useConnection, useMissionInvalidation } from "@/live/index.ts";
import {
  fetchFleetPage,
  fetchFleetSpacecraft,
  type FleetOne,
  type FleetSpacecraft,
} from "./api.ts";
import { FLEET_POLL_OFFLINE_S } from "./useFleetRoster.ts";

/** A telemetry push sets the row's last-heard time at most this often (the header reads whole seconds). */
const HEARD_PATCH_MS = 1_000;

/**
 * One spacecraft's fleet row and its neighbours for the detail screen: `GET /fleet/spacecraft/scid:<n>`
 * (R50a), a read of its own, so the screen asks no other read first. Kept right by the mission's
 * invalidation hints and polled while offline. It does not subscribe to the `fleet` push: that
 * stream is for the screens that draw the fleet.
 *
 * A craft in contact pushes `telemetry` all the time (QA-12501). What a telemetry push changes in
 * the row is when the craft was last heard, and the push says that itself (`last_received_at` is
 * set from it, at most once a second), so it is not read again for it; the row is read for a
 * telemetry push only when it shows the craft as stale or never heard, because its state is about to
 * change. Alarms, limits, spacecraft and commanding hints read it again, in the screen's tick.
 */
export function useFleetSpacecraft(
  missionId: Readonly<Ref<MissionId | null>>,
  scid: Readonly<Ref<Scid | null>>,
): Readonly<{ state: Readonly<Ref<RemoteState<FleetOne>>>; refetch: () => void }> {
  const key = computed(() =>
    missionId.value === null || scid.value === null
      ? null
      : { missionId: missionId.value, scid: scid.value },
  );
  const read = useRemoteQuery(key, (k, signal) =>
    fetchFleetSpacecraft(k.missionId, `scid:${k.scid}`, signal),
  );
  /** What the screen shows: the read, with the last-heard time of the pushes patched in. */
  const state = shallowRef<RemoteState<FleetOne>>(read.state.value);
  watch(read.state, (next) => (state.value = next));
  /** A hint for other spacecraft does not touch this screen (R54); until the row is read it is an aggregate. */
  const focus = {
    spacecraftIds: () => {
      const held = state.value;
      return held.status === "ready" ? [held.value.spacecraft.id] : null;
    },
  };
  useMissionInvalidation(
    missionId,
    ["alarms", "limits", "spacecraft", "commanding"],
    read.refetch,
    { focus, together: true },
  );
  const connection = useConnection();
  let patchedAt = 0;
  const heard = () => {
    const held = state.value;
    const now = Date.now();
    if (held.status !== "ready" || connection.value !== "live" || now - patchedAt < HEARD_PATCH_MS)
      return;
    patchedAt = now;
    state.value = {
      ...held,
      value: {
        ...held.value,
        spacecraft: { ...held.value.spacecraft, last_received_at: new Date(now).toISOString() },
      },
    };
  };
  const statusMayChange = () => {
    const held = state.value;
    return (
      held.status === "ready" &&
      (held.value.spacecraft.stale || held.value.spacecraft.state === "never_heard")
    );
  };
  useMissionInvalidation(missionId, ["telemetry"], read.refetch, {
    focus,
    together: true,
    onTouch: heard,
    when: statusMayChange,
  });
  let poll: ReturnType<typeof setInterval> | null = null;
  const stopPoll = () => {
    if (poll !== null) clearInterval(poll);
    poll = null;
  };
  watch(
    connection,
    (now, before) => {
      stopPoll();
      if (now !== "live") poll = setInterval(read.refetch, FLEET_POLL_OFFLINE_S * 1000);
      else if (before === "offline") read.refetch();
    },
    { immediate: true },
  );
  onScopeDispose(stopPoll);
  return { state, refetch: read.refetch };
}

/**
 * The plane's spacecraft for the ring, read by the spacecraft's name: the server reads the plane, so the read goes out
 * at setup beside the craft's own row instead of after it (QA-9401, R120).
 */
export function usePlanePeersOf(
  missionId: Readonly<Ref<MissionId | null>>,
  craft: Readonly<Ref<string | null>>,
): Readonly<{ peers: Readonly<Ref<readonly FleetSpacecraft[]>> }> {
  const key = computed(() =>
    missionId.value === null || craft.value === null
      ? null
      : { missionId: missionId.value, craft: craft.value },
  );
  const read = useRemoteQuery(key, async (k, signal) => {
    const page = await fetchFleetPage(k.missionId, { planeOf: k.craft }, { limit: 200, signal });
    return page.ok ? { ok: true as const, value: page.value.spacecraft } : page;
  });
  return {
    peers: computed(() => (read.state.value.status === "ready" ? read.state.value.value : [])),
  };
}

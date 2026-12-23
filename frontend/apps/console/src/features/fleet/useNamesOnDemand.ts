import { shallowRef, type Ref } from "vue";
import { spacecraftIdParam, type MissionId, type SpacecraftId } from "@/api/index.ts";
import { useSpacecraftNames } from "./useSpacecraftNames.ts";

/**
 * Names for a screen whose rows carry spacecraft ids all over its model (a plan, a re-plan, an event
 * log): `nameOf(id)` answers from the cache, and an id it does not know yet is collected and asked
 * for in the next tick, in chunks of 100 (`useSpacecraftNames`), never one request per spacecraft and
 * never the fleet. The caller sees `null` until the answer lands, then the render runs again.
 */
export function useNamesOnDemand(missionId: Readonly<Ref<MissionId | null>>) {
  const wanted = shallowRef<ReadonlySet<SpacecraftId>>(new Set());
  const names = useSpacecraftNames(missionId, () => wanted.value);
  let pending = new Set<SpacecraftId>();
  let scheduled = false;
  function flush() {
    scheduled = false;
    wanted.value = new Set([...wanted.value, ...pending]);
    pending = new Set();
  }
  return (id: string | null): Readonly<{ name: string; scid: number }> | null => {
    if (id === null || id === "") return null;
    const key = spacecraftIdParam(id);
    if (key === null) return null;
    const found = names.nameOf(key);
    if (found === null && !wanted.value.has(key) && !pending.has(key)) {
      pending.add(key);
      if (!scheduled) {
        scheduled = true;
        queueMicrotask(flush);
      }
    }
    return found === null ? null : { name: found.name, scid: found.scid };
  };
}

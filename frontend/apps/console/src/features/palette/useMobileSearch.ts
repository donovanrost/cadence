import type { MissionId } from "@/api/index.ts";
import { computed, type Ref } from "vue";
import { useMissionInvalidation } from "@/live/index.ts";
import { useNow } from "@/ui";
import { usePeopleNames } from "@/features/commands/index.ts";
import { useFleetRows, useSpacecraftNames } from "@/features/fleet/index.ts";
import { alarmItems, phoneSpacecraftItems, requestItems } from "./mobile.ts";
import { useSpacecraftHits } from "./useSpacecraftHits.ts";
import { useRequestHits } from "./useRequestHits.ts";
import { useAlarmSearch } from "./useAlarmSearch.ts";
import type { Group, PaletteItem } from "./results.ts";

export type SourceState = "loading" | "ready" | "failed";

/**
 * The phone sheet's three reads. The requests, the alarms and the spacecraft are searched on the server as the text settles (#827: the worst 200
 * alarms are not the alarms; R50c: no spacecraft list is read). Each group reports its own state: a failed read shows its own Try
 * again (ux 68d12603).
 */
export function useMobileSearch(missionId: Ref<MissionId>, raw: Ref<string>) {
  const now = useNow();
  const text = computed(() => raw.value.trim().toLowerCase());
  const requests = useRequestHits(missionId, raw, 250);
  useMissionInvalidation(missionId, ["commanding"], requests.retry);
  const nameOf = usePeopleNames();

  /** The spacecraft the text names: the server's name search, as the text settles. */
  const hits = useSpacecraftHits(missionId, raw, 250);
  const spacecraft = hits.rows;
  /** The found spacecraft's plane and state, one read of at most 20 rows by id (R66). */
  const found = useFleetRows(missionId, () => spacecraft.value.map((sc) => sc.id));
  const alarms = useAlarmSearch(missionId, raw, spacecraft);
  /** Each alarm's spacecraft, named by one lookup of the ids the alarms hold. */
  const names = useSpacecraftNames(missionId, () =>
    alarms.alarms.value.flatMap((a) => (a.spacecraft_id ? [a.spacecraft_id] : [])),
  );

  const items = computed<PaletteItem[]>(() => {
    const t = now.value.getTime();
    return [
      ...(alarms.state.value === "ready"
        ? alarmItems(alarms.alarms.value, names.nameOf, text.value, t)
        : []),
      ...requestItems(requests.rows.value, text.value, nameOf, t),
      ...phoneSpacecraftItems(spacecraft.value, text.value, found.rowOf),
    ];
  });

  const stateOf = (s: { status: string }): SourceState =>
    s.status === "ready" ? "ready" : s.status === "loading" ? "loading" : "failed";
  const sources = computed<Readonly<Partial<Record<Group, SourceState>>>>(() => ({
    Alarms: alarms.state.value,
    Requests: stateOf(requests.state.value),
    Spacecraft: stateOf(hits.state.value),
  }));
  const retry: Readonly<Partial<Record<Group, () => void>>> = {
    Alarms: alarms.retry,
    Requests: requests.retry,
    Spacecraft: hits.retry,
  };
  const pending = computed(() => Object.values(sources.value).includes("loading"));
  return { items, sources, retry, pending, alarmsTruncated: alarms.truncated };
}

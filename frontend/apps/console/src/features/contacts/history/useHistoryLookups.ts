import { computed, type Ref } from "vue";
import { spacecraftIdParam, useRemoteQuery, type MissionId } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import { useSpacecraftNames } from "@/features/fleet/index.ts";
import { fetchStations } from "../api/index.ts";
import type { Pass } from "../api/index.ts";
import { isHandStarted, type HandStartedContact } from "../handStarted.ts";
import type { HistoryQuery } from "./history.ts";
import type { HistoryNames } from "./words.ts";

/** History's names: the station options, a row's spacecraft, the filter words. */
export function useHistoryLookups(missionId: Ref<MissionId>, query: Ref<HistoryQuery>) {
  /** The spacecraft filter's chosen craft, by id (the picker searches; this names the filter line). */
  const chosen = useSpacecraftNames(missionId, () => {
    const id = spacecraftIdParam(query.value.spacecraftId ?? undefined);
    return id === null ? [] : [id];
  });
  const stations = useRemoteQuery(missionId, (id, signal) => fetchStations(id, signal));
  useMissionInvalidation(missionId, ["configuration"], stations.refetch);

  /** The row's own name: a pass or contact carries its spacecraft; a deleted one keeps its rows (contacts.md). */
  function spacecraftName(r: Pass | HandStartedContact): string {
    // A hand-started contact whose endpoints map to no spacecraft, or several, has none (api).
    return r.spacecraft?.name ?? (isHandStarted(r) ? "—" : "Deleted spacecraft");
  }
  const stationOptions = computed(() =>
    stations.state.value.status === "ready"
      ? stations.state.value.value.stations.map((s) => ({
          value: s.id,
          label: s.display_name ?? s.code ?? s.id,
        }))
      : [],
  );
  const label = (options: readonly { value: string; label: string }[], id: string | null) =>
    id === null ? null : (options.find((o) => o.value === id)?.label ?? id);
  /** The chosen spacecraft's name, or its id until the lookup answers (never blank). */
  function spacecraftLabel(): string | null {
    const id = spacecraftIdParam(query.value.spacecraftId ?? undefined);
    return id === null ? null : (chosen.nameOf(id)?.name ?? query.value.spacecraftId);
  }
  const names = computed<HistoryNames>(() => ({
    states: query.value.states,
    spacecraft: spacecraftLabel(),
    station: label(stationOptions.value, query.value.station),
  }));
  return { spacecraftName, stationOptions, names };
}

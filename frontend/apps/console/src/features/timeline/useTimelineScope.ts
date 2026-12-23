import { computed, type ComputedRef } from "vue";
import type { RouteLocationNormalizedLoaded, Router } from "vue-router";
import { scid as scidReader, useRemoteQuery, type MissionId } from "@/api/index.ts";
import { firstOfText } from "@/api/omittedText.ts";
import { fetchSpacecraftNames, useFleetPlanes } from "@/features/fleet/index.ts";
import {
  scopeOptions,
  scopeQuery,
  scopeValue,
  timelineScope,
  type ScopeSpacecraft,
  type TimelineScope,
} from "./model.ts";

/**
 * The Timeline's scope (backlog §2): `?sc=<scid>` is one spacecraft, resolved by one lookup of that
 * SCID, never the fleet; `?plane=` one plane of those the fleet flies (the envelope's `planes`);
 * else the whole fleet. Investigate's History tab and B2 link pass `?sc=`.
 */
export function useTimelineScope(
  missionId: ComputedRef<MissionId>,
  route: RouteLocationNormalizedLoaded,
  router: Router,
) {
  const scid = computed(() => {
    const n = typeof route.query.sc === "string" ? Number(route.query.sc) : NaN;
    return Number.isInteger(n) && n >= 0 ? scidReader(n) : null;
  });
  const named = useRemoteQuery(
    computed(() => (scid.value === null ? null : { m: missionId.value, scid: scid.value })),
    async (k, signal) => {
      const found = await fetchSpacecraftNames(k.m, { scids: [k.scid] }, signal);
      return found.ok ? { ok: true as const, value: found.value[0] ?? null } : found;
    },
  );
  const namedScope = computed<ScopeSpacecraft | null>(() => {
    const state = named.state.value;
    const row = state.status === "ready" ? state.value : null;
    return row ? { id: row.id, scid: row.scid, name: row.name } : null;
  });
  const scope = computed<TimelineScope>(() => timelineScope(route.query, namedScope.value));
  const planes = useFleetPlanes(missionId);
  const replace = (change: Record<string, string | undefined>) =>
    router
      .replace({ query: { ...route.query, ...change } })
      .catch((e: unknown) => console.error("Navigation failed", e));
  const scopeModel = computed<string>({
    get: () => scopeValue(scope.value),
    set: (v) => void replace(scopeQuery(v)),
  });
  return {
    scid,
    named,
    scope,
    scopeModel,
    scopeChoices: computed(() => scopeOptions(planes.planes.value, scope.value)),
    /** "First N of M planes." when the fleet flies more planes than the read lists. */
    scopeHint: computed(() => firstOfText(planes.planes.value, "planes")),
    /** The search that picks one spacecraft; its SCID goes in the URL. */
    pickScope: (sc: { scid: number } | null) =>
      replace(scopeQuery(sc === null ? "fleet" : `sc:${sc.scid}`)),
  };
}

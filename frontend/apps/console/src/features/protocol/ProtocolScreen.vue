<script setup lang="ts">
import { computed, ref } from "vue";
import { useRoute, useRouter } from "vue-router";
import { usePagedQuery, useRemoteQuery } from "@/api/index.ts";
import { useConnection, useMissionInvalidation } from "@/live/index.ts";
import { useMissionScope } from "@/shell/index.ts";
import { ApButton, ApPageHeader, ApSelect, formatAbsolute } from "@/ui";
import { TelemetryTabs } from "@/features/dashboards/index.ts";
import { useFleet } from "@/features/fleet/index.ts";
import { fetchAnomalies, fetchAnomalySummary, type AnomalyKey } from "./api.ts";
import { parseProtocolQuery, windowFrom, windows, WINDOW_WORDS } from "./query.ts";
import AnomaliesPanel from "./AnomaliesPanel.vue";
import FindingsPanel from "./FindingsPanel.vue";
import KindFilter from "./KindFilter.vue";

/**
 * Ops › Telemetry › Protocol (#1211 plan): what the protocol layer refused or couldn't make sense
 * of, mission-wide. P1 groups findings by kind and cause (rule 7); P2 lists them a page at a time.
 * Filters live in the URL. Both refetch on `protocol_anomalies` (#1238); Refresh moves the window's
 * start up to now. Offline, the page says it isn't updating.
 */
const scope = useMissionScope();
const route = useRoute();
const router = useRouter();
const missionId = computed(() => scope.value.mission.id);
const query = computed(() => parseProtocolQuery(route.query));
const go = (patch: Record<string, string | undefined>) =>
  router
    .replace({ query: { ...route.query, ...patch } })
    .catch((e: unknown) => console.error("Navigation failed", e));

/** The window ends when the reads were made; Refresh reads again up to now. */
const readAt = ref(Date.now());
const from = computed(() => windowFrom(query.value.window, readAt.value));
const summary = useRemoteQuery(
  computed(() => ({ missionId: missionId.value, from: from.value, to: null })),
  (k, signal) => fetchAnomalySummary(k, signal),
);
const key = computed((): AnomalyKey => ({
  missionId: missionId.value,
  kinds: query.value.kinds,
  spacecraftId: query.value.spacecraftId,
  sourceEndpointId: null,
  from: from.value,
  to: null,
}));
const pages = usePagedQuery(key, fetchAnomalies, (a) => a.id, { scopeOf: (k) => k.missionId });
function refresh() {
  readAt.value = Date.now();
}
useMissionInvalidation(missionId, ["protocol_anomalies"], () => {
  summary.refetch();
  pages.refetch();
});
const connection = useConnection();
const offline = computed(() => connection.value !== "live");

const fleet = useFleet(missionId);
const ALL = "all";
const spacecraftOptions = computed(() => [
  { value: ALL, label: "All spacecraft" },
  ...(fleet.state.value.status === "ready"
    ? fleet.state.value.value.spacecraft.map((sc) => ({
        value: sc.id,
        label: sc.scid === null ? sc.name : `${sc.name} (SCID ${sc.scid})`,
      }))
    : []),
]);
const windowOptions = windows.map((w) => ({ value: w, label: WINDOW_WORDS[w] }));
const filtered = computed(() => query.value.kinds.length > 0 || query.value.spacecraftId !== null);
const clear = () => go({ kind: undefined, spacecraft: undefined });
</script>

<template>
  <ApPageHeader
    :label="`${scope.mission.name} · telemetry`"
    title="Protocol anomalies"
    size="reading"
  >
    <span class="flex flex-wrap items-center gap-2">
      <span v-if="offline" role="status" class="text-sm text-caution-text"
        >Not updating: the live connection is down.</span
      >
      <span class="font-mono text-sm text-text-3"
        >Read at {{ formatAbsolute(new Date(readAt)) }}</span
      >
      <ApButton variant="secondary" @click="refresh">Refresh</ApButton>
    </span>
  </ApPageHeader>
  <TelemetryTabs active="protocol" />
  <div class="flex flex-wrap items-end gap-3">
    <div class="w-[200px]">
      <ApSelect
        :model-value="query.window"
        label="Window"
        size="compact"
        :options="windowOptions"
        @update:model-value="(v) => go({ window: v === '24h' ? undefined : v })"
      />
    </div>
    <div class="w-[240px]">
      <ApSelect
        :model-value="query.spacecraftId ?? ALL"
        label="Spacecraft"
        size="compact"
        :options="spacecraftOptions"
        @update:model-value="(v) => go({ spacecraft: v === ALL ? undefined : v })"
      />
    </div>
    <KindFilter :chosen="query.kinds" @kind="(k) => go({ kind: k })" />
    <ApButton v-if="filtered" size="compact" variant="ghost" @click="clear">Clear filters</ApButton>
  </div>
  <FindingsPanel
    :state="summary.state.value"
    :window-words="WINDOW_WORDS[query.window]"
    @retry="summary.refetch"
  />
  <AnomaliesPanel :pages="pages" :filtered="filtered" @clear="clear" />
</template>

<script setup lang="ts">
import { scidParam } from "@/api/index.ts";
import type { SpacecraftTab } from "@/shell";
import { computed } from "vue";
import { useRoute } from "vue-router";
import { useFleetPosture, useMissionScope } from "@/shell/index.ts";
import { ApButton, ApEmptyState, ApPanel, ApRemote } from "@/ui";
import { useFleetSpacecraft } from "@/features/fleet/index.ts";
import InvestigateTab from "./InvestigateTab.vue";
import NotBuiltTab from "./NotBuiltTab.vue";
import HistoryTab from "./history/HistoryTab.vue";
import PointsTab from "./points/PointsTab.vue";
import UplinkTab from "./uplink/UplinkTab.vue";
import PassesTab from "./passes/PassesTab.vue";
import ConfigurationTab from "./configuration/ConfigurationTab.vue";
import TelemetryTab from "./telemetry/TelemetryTab.vue";
import SpacecraftHeader from "./SpacecraftHeader.vue";
import { heroStatus } from "./model.ts";
import { useSpacecraftAlarms } from "./useInvestigate.ts";

/** Spacecraft detail (route ops.spacecraft): shared header + tabs; J2 Investigate is the first tab. */
const scope = useMissionScope();
const route = useRoute("ops.spacecraft");
const missionId = computed(() => scope.value.mission.id);
const scid = computed(() => scidParam(route.params.scId));
/** The spacecraft's fleet row and its neighbours, `scid:<n>` straight from the route (R50c). */
const fleet = useFleetSpacecraft(missionId, scid);
/** Ground limits configured, from the shell's /counts posture (#847); assumed until it answers. */
const posture = useFleetPosture();

const tab = computed((): SpacecraftTab => route.params.tab || "investigate");
/** The alarm read goes by the SCID too (the server resolves `scid:<n>`), so it needs no lookup first. */
const alarms = useSpacecraftAlarms(
  missionId,
  computed(() => (scid.value === null ? null : `scid:${scid.value}`)),
);
const lookup = computed(() => {
  const state = fleet.state.value;
  if (state.status !== "ready") return null;
  const a = alarms.state.value;
  return {
    sc: state.value.spacecraft,
    prev: state.value.prev,
    next: state.value.next,
    hero: heroStatus(
      state.value.spacecraft,
      a.status === "ready" ? a.value.alarms : null,
      state.receivedAt.getTime(),
    ),
  };
});
/** The SCID is in no spacecraft of this mission: a state of its own, not a failed read. */
const notFound = computed(() => {
  if (scid.value === null) return true;
  const state = fleet.state.value;
  return state.status === "failed" && state.error.kind === "not_found";
});
</script>

<template>
  <!-- Console layout from the `console` breakpoint up; below it the whole screen scrolls. -->
  <div class="flex min-h-0 flex-1 flex-col gap-3 max-console:overflow-auto">
    <ApPanel v-if="notFound" index="A1" title="Spacecraft" flush>
      <ApEmptyState
        headline="Spacecraft not found"
        :sentence="`No spacecraft with SCID ${String(route.params.scId)} in ${scope.mission.name}.`"
      >
        <ApButton size="compact" :to="{ name: 'ops.fleet' }">Back to fleet</ApButton>
      </ApEmptyState>
    </ApPanel>
    <template v-else-if="scid !== null">
      <!-- The header shows its structure from the route's SCID while the row is read, so the tab
           below it does not shift when the row lands (QA-MS301); the tabs read by SCID too (R94).
           ApRemote speaks only for a failed read. -->
      <ApRemote
        v-if="fleet.state.value.status === 'failed'"
        :state="fleet.state.value"
        @retry="fleet.refetch"
      />
      <SpacecraftHeader
        v-else
        :sc="lookup?.sc ?? null"
        :scid="scid"
        :hero="lookup?.hero ?? null"
        :prev="lookup?.prev ?? null"
        :next="lookup?.next ?? null"
        :tab="tab"
      />
      <InvestigateTab
        v-if="tab === 'investigate'"
        :key="scid"
        :scid="scid"
        :sc="lookup?.sc ?? null"
        :row="fleet.state.value"
        :alarms="alarms.state.value"
        :more="{
          load: () => void alarms.more(),
          busy: alarms.moreBusy.value,
          failed: alarms.moreError.value !== null,
        }"
        :limits-configured="posture?.limits_configured !== false"
        @retry="alarms.refetch"
        @retry-row="fleet.refetch"
      />
      <TelemetryTab
        v-else-if="tab === 'telemetry'"
        :key="`t-${scid}`"
        :scid="scid"
        :sc="lookup?.sc ?? null"
      />
      <ConfigurationTab v-else-if="tab === 'configuration'" :key="`c-${scid}`" :scid="scid" />
      <PassesTab
        v-else-if="tab === 'passes'"
        :key="`p-${scid}`"
        :scid="scid"
        :sc="lookup?.sc ?? null"
      />
      <UplinkTab
        v-else-if="tab === 'uplink'"
        :key="`u-${scid}`"
        :scid="scid"
        :sc="lookup?.sc ?? null"
      />
      <HistoryTab
        v-else-if="tab === 'history'"
        :key="`h-${scid}`"
        :scid="scid"
        :sc="lookup?.sc ?? null"
      />
      <PointsTab v-else-if="tab === 'points'" :key="`pt-${scid}`" :scid="scid" />
      <NotBuiltTab v-else-if="lookup" :tab="tab" :sc="lookup.sc" />
    </template>
  </div>
</template>

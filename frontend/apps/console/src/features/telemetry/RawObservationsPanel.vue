<script setup lang="ts">
import type { MissionId, PointId, SpacecraftId } from "@/api/index.ts";
import { ApPanel } from "@/ui";
import { ObservationsView, type TimeAxis } from "@/features/investigate/index.ts";
import { resolveWindow, type WindowSel } from "./window.ts";

/**
 * T4 (#695): the raw observations behind the plot, for exactly one spacecraft × point (the limit
 * bands' rule); with several series there's no read (rule 7: never one per series).
 */
const props = defineProps<{
  missionId: MissionId;
  single: Readonly<{ p: PointId; sc: SpacecraftId }> | null;
  window: WindowSel;
  axis: TimeAxis;
}>();
const resolve = () => {
  const w = resolveWindow(props.window, new Date());
  return { from: new Date(w.from), to: new Date(w.to) };
};
</script>

<template>
  <ApPanel index="T4" title="Raw observations" flush>
    <p v-if="single === null" class="m-0 px-4 py-3 text-md text-text-2">
      Plot one spacecraft and one point to see its raw observations.
    </p>
    <ObservationsView
      v-else
      :mission-id="missionId"
      :point-id="single.p"
      :spacecraft-id="single.sc"
      :window-key="JSON.stringify(window)"
      :resolve-window="resolve"
      :axis="axis"
      :live="window.kind === 'preset'"
    />
  </ApPanel>
</template>

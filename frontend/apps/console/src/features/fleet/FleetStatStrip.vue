<script setup lang="ts">
import { computed } from "vue";
import { formatCount, ApStatStrip, ApStatTile } from "@/ui";
import type { FleetEnvelope, MatchedCounts } from "./api.ts";
import { statTiles } from "./stats.ts";

/**
 * Six stat tiles (Now spec, Stat strip). Counts partition the fleet; unknowns render `—`. `linked`
 * (Now): each tile opens the list behind its number. `matched` (Fleet under a filter, R66): the
 * tiles count the spacecraft the filter keeps, and the line above says so in the filter's words;
 * the title of the screen keeps the mission's total.
 */
const props = defineProps<{
  fleet: FleetEnvelope;
  linked?: boolean;
  matched?: MatchedCounts;
  /** The filter in words (`plane 07 + critical`), named when `matched` is. */
  filterWords?: string;
}>();
const tiles = computed(() => statTiles(props.fleet, props.matched));
const label = computed(() =>
  props.matched === undefined
    ? "Fleet status"
    : `Fleet status for ${props.filterWords ?? "filter"}`,
);
</script>

<template>
  <div class="flex flex-none flex-col gap-1.5">
    <p v-if="matched" class="m-0 font-mono text-xs text-text-3" data-testid="strip-scope">
      Counts for {{ filterWords }} · {{ formatCount(matched.total) }} of
      {{ formatCount(fleet.counts.total) }} spacecraft
    </p>
    <ApStatStrip :label="label" :columns="6">
      <ApStatTile
        v-for="tile in tiles"
        :key="tile.label"
        :label="tile.label"
        :value="tile.value"
        :caption="tile.caption"
        :state="tile.state"
        v-bind="{
          ...(tile.denominator === undefined ? {} : { denominator: tile.denominator }),
          ...(tile.captionState === undefined ? {} : { captionState: tile.captionState }),
          ...(linked ? { to: tile.to } : {}),
        }"
      />
    </ApStatStrip>
  </div>
</template>

<script setup lang="ts">
import type { RemoteState } from "@/api/index.ts";
import {
  formatClock,
  formatCount,
  ApButton,
  ApEmptyState,
  ApEventLine,
  ApPanel,
  ApRemote,
} from "@/ui";
import type { LogLine } from "./eventLog.ts";

/** B2 · Event log: the spacecraft's last 24 h (mission events + this alarm's lifecycle actions). */
defineProps<{
  state: RemoteState<unknown>;
  lines: readonly LogLine[];
  scid: number;
  /**
   * The shown alarm's own events (QA-13201): how many are loaded of how many the episode has, and
   * whether older ones can be paged in. The note says so whenever some are not here.
   */
  episodeEvents?:
    | Readonly<{
        loaded: number;
        total: number;
        canLoadOlder: boolean;
        busy: boolean;
        failed: boolean;
      }>
    | undefined;
}>();
defineEmits<{ retry: []; older: [] }>();
</script>

<template>
  <ApPanel index="B2" title="Event log" pane flush>
    <template #meta>
      <RouterLink
        :to="{ name: 'ops.timeline', query: { sc: String(scid) } }"
        class="max-md:hit-44 text-text-3 no-underline hover:text-readout"
        >Full timeline →</RouterLink
      >
    </template>
    <ApRemote :state="state" loading-label="LOADING EVENTS…" @retry="$emit('retry')">
      <div
        v-if="episodeEvents && episodeEvents.total > episodeEvents.loaded"
        role="status"
        class="flex flex-wrap items-center gap-x-3 gap-y-1 border-b border-hairline px-3 py-2 text-sm text-text-2"
      >
        <span
          >Showing the newest {{ formatCount(episodeEvents.loaded) }} of
          {{ formatCount(episodeEvents.total) }} alarm events.</span
        >
        <ApButton
          v-if="episodeEvents.canLoadOlder"
          size="compact"
          variant="ghost"
          :disabled="episodeEvents.busy"
          @click="$emit('older')"
          >{{
            episodeEvents.busy ? "Loading older alarm events…" : "Show older alarm events"
          }}</ApButton
        >
        <span v-if="episodeEvents.failed">Could not load older alarm events. Try again.</span>
      </div>
      <ApEmptyState v-if="lines.length === 0" headline="No events in the last 24 h" />
      <ol v-else class="m-0 list-none px-4 py-2">
        <ApEventLine
          v-for="line in lines"
          :key="line.key"
          :time="`${formatClock(new Date(line.at))}Z`"
          :datetime="line.at"
          :state="line.state"
          >{{ line.text
          }}<template v-if="line.sampleTo">
            ·
            <RouterLink :to="line.sampleTo" class="text-readout hover:underline"
              >Show sample</RouterLink
            ></template
          ></ApEventLine
        >
      </ol>
    </ApRemote>
  </ApPanel>
</template>

<script setup lang="ts">
import { computed } from "vue";
import type { MissionId } from "@/api/index.ts";
import { ApCallout, formatShort } from "@/ui";
import { useOpenRefusals } from "./useOpenRefusals.ts";
import { refusalLines } from "./words.ts";

/**
 * Now · relay refusals happening now (#1211 plan): one callout above the action queue, a line per
 * (relay, cause) (rule 7), each to Telemetry › Protocol. Polled every 30 s through the shared read
 * until telemetry's attention source lands (it will carry these same lines). Never nominal when it
 * can't know: offline or degraded receipts say so; a failed read says it couldn't check.
 */
const props = defineProps<{ missionId: MissionId }>();
const open = useOpenRefusals(props.missionId);
const ready = computed(() => (open.state.value.status === "ready" ? open.state.value.value : null));
const lines = computed(() => (ready.value ? refusalLines(ready.value.refusals) : []));
const to = { name: "ops.protocol" as const, query: { kind: "relay_origin_unavailable" } };
</script>

<template>
  <ApCallout v-if="lines.length > 0" tone="caution">
    <ul class="m-0 flex list-none flex-col gap-1 p-0">
      <li v-for="l in lines" :key="l.key">
        <RouterLink :to="to" class="text-readout underline">{{ l.text }}</RouterLink>
      </li>
    </ul>
    <p class="m-0 mt-1 text-sm text-text-3">
      Raw evidence is kept and can be replayed.
      <template v-if="ready?.truncated"> More than 200 are refused; the list is cut.</template>
      <template v-if="open.offline.value">
        Shown as read at {{ formatShort(new Date(ready?.observed_at ?? 0)) }}: the live connection
        is down.</template
      >
      <template v-else-if="ready?.receipts === 'degraded'">
        May be out of date: Cadence couldn't read when these spacecraft were last heard.</template
      >
    </p>
  </ApCallout>
  <p
    v-else-if="open.state.value.status === 'failed'"
    role="status"
    class="m-0 text-sm text-caution-text"
  >
    Couldn't check for refused relay telemetry.
  </p>
</template>

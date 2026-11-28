<script setup lang="ts">
import { computed } from "vue";
import { useRemoteQuery, type MissionId, type SpacecraftId } from "@/api/index.ts";
import { ApButton, ApCallout, ApPanel, ApRemote, formatShort } from "@/ui";
import { fetchAnomalies } from "./api.ts";
import { useOpenRefusals } from "./useOpenRefusals.ts";
import { causeWords, detailWords, endpointName, kindWords, refusalLines } from "./words.ts";

/**
 * Investigate › Protocol (#1211 plan): this craft's open relay refusal (from the one shared
 * open-refusals read, console's note) and its newest anomalies of the last 24 h, with the whole
 * list a click away in Telemetry › Protocol, filtered to the craft. One read for the craft on its
 * own page; nothing per spacecraft in a list.
 */
const props = defineProps<{ missionId: MissionId; spacecraftId: SpacecraftId }>();
const SHOWN = 5;
const open = useOpenRefusals(props.missionId);
const refusal = computed(() => {
  const s = open.state.value;
  if (s.status !== "ready") return null;
  const mine = s.value.refusals.filter((r) => r.spacecraft.id === props.spacecraftId);
  return refusalLines(mine)[0] ?? null;
});
const recent = useRemoteQuery(
  computed(() => ({ missionId: props.missionId, spacecraftId: props.spacecraftId })),
  (k, signal) =>
    fetchAnomalies(
      {
        missionId: k.missionId,
        kinds: [],
        spacecraftId: k.spacecraftId,
        sourceEndpointId: null,
        from: null,
        to: null,
      },
      null,
      signal,
    ),
);
const all = computed(() => ({
  name: "ops.protocol" as const,
  query: { spacecraft: props.spacecraftId },
}));
</script>

<template>
  <ApPanel title="Protocol" flush>
    <ApCallout v-if="refusal" tone="caution" class="m-3">
      {{ refusal.text }}
      <template v-if="open.offline.value">
        Shown as last read: the live connection is down.</template
      >
    </ApCallout>
    <ApRemote
      :state="recent.state.value"
      loading-label="Reading anomalies…"
      @retry="recent.refetch"
    >
      <template #default="{ value }">
        <p v-if="value.items.length === 0" class="m-0 px-4 py-3 text-sm text-text-3">
          No protocol anomalies in the last 24 hours.
        </p>
        <ul v-else class="m-0 list-none p-0">
          <li
            v-for="a in value.items.slice(0, SHOWN)"
            :key="a.id"
            class="flex flex-col gap-0.5 border-t border-hairline px-4 py-2 first:border-t-0"
          >
            <span class="text-sm text-readout"
              >{{ kindWords(a.kind)
              }}{{
                a.kind !== "relay_origin_unavailable" && causeWords(a.cause)
                  ? ` · ${causeWords(a.cause)}`
                  : ""
              }}</span
            >
            <span class="font-mono text-xs text-text-3"
              >{{ formatShort(new Date(a.recorded_at))
              }}{{ a.source_endpoint ? ` · ${endpointName(a.source_endpoint)}` : ""
              }}{{ detailWords(a) ? ` · ${detailWords(a)}` : "" }}</span
            >
          </li>
        </ul>
        <div class="border-t border-hairline px-4 py-2">
          <ApButton size="compact" variant="ghost" :to="all"
            >{{ value.items.length > SHOWN ? "All of them" : "Open" }} in Telemetry ›
            Protocol</ApButton
          >
        </div>
      </template>
    </ApRemote>
  </ApPanel>
</template>

<script setup lang="ts">
import { useRoute } from "vue-router";
import { decoders, isKnown, type RemoteState } from "@/api/index.ts";
import { ApEmptyState, ApListRow, ApPanel, ApRemote, formatCount } from "@/ui";
import type { AnomalySummary, Finding } from "./api.ts";
import { endpointName, findingCrafts, findingHeadline } from "./words.ts";

/**
 * P1 Findings (#1211 plan): one row per (kind, cause), newest finding first. The headline is how
 * many spacecraft and over what span, never the row count, which grows with the evidence rate
 * while a circuit is open (ops.md). A finding's title filters P2 to its kind.
 */
defineProps<{ state: RemoteState<AnomalySummary>; windowWords: string }>();
defineEmits<{ retry: [] }>();
const route = useRoute();
const filterTo = (f: Finding) =>
  isKnown(f.kind) ? { query: { ...route.query, kind: f.kind } } : null;
const through = (f: Finding) =>
  f.source_endpoints.length
    ? `Arrived on ${f.source_endpoints.map(endpointName).join(", ")}.`
    : null;
const sentence = (f: Finding) =>
  [f.spacecraft.length ? `${findingCrafts(f)}.` : null, through(f)]
    .filter((w): w is string => w !== null)
    .join(" ");
</script>

<template>
  <ApPanel index="P1" title="Findings" flush>
    <ApRemote :state="state" loading-label="Reading the findings…" @retry="$emit('retry')">
      <template #default="{ value }">
        <ApEmptyState
          v-if="value.groups.length === 0"
          :headline="`No protocol anomalies · ${windowWords.toLowerCase()}`"
          sentence="The protocol layer refused nothing and made sense of every frame in this window."
        />
        <p
          v-if="decoders.omittedOf(value.groups) > 0"
          role="status"
          class="m-0 border-b border-hairline px-3 py-2 text-sm text-text-2"
        >
          Showing the first {{ formatCount(value.groups.length) }} of
          {{ formatCount(value.groups.length + decoders.omittedOf(value.groups)) }} findings.
        </p>
        <ul v-if="value.groups.length > 0" class="m-0 list-none p-0">
          <ApListRow
            v-for="f in value.groups"
            :key="`${isKnown(f.kind) ? f.kind : f.kind.unrecognized}|${f.cause === null ? '' : isKnown(f.cause) ? f.cause : f.cause.unrecognized}`"
            state="caution"
            :sentence="sentence(f)"
            :meta="`${formatCount(f.anomalies)} ${f.anomalies === 1 ? 'anomaly' : 'anomalies'}`"
          >
            <template #title>
              <RouterLink
                v-if="filterTo(f)"
                :to="filterTo(f) ?? {}"
                class="text-readout no-underline hover:underline"
                >{{ findingHeadline(f) }}</RouterLink
              >
              <template v-else>{{ findingHeadline(f) }}</template>
            </template>
          </ApListRow>
        </ul>
      </template>
    </ApRemote>
  </ApPanel>
</template>

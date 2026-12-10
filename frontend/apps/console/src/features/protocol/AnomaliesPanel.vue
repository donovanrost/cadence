<script setup lang="ts">
import { describeApiError, type PagedQuery } from "@/api/index.ts";
import {
  ApButton,
  ApEmptyState,
  ApPanel,
  ApRemote,
  ApTable,
  formatAbsolute,
  formatCount,
  type ApColumn,
} from "@/ui";
import type { Anomaly } from "./api.ts";
import { anomalyCraft, causeWords, detailWords, endpointName, kindWords } from "./words.ts";

/**
 * P2 Anomalies (#1211 plan): newest first, a page at a time (Load more by meta.next_cursor). There's
 * no total (ops.md: a count over this table isn't free), so the footer says how many are shown.
 * A craft links to its Investigate tab; a name the server couldn't resolve is dropped, never an id.
 */
defineProps<{ pages: PagedQuery<Anomaly, null>; filtered: boolean }>();
defineEmits<{ clear: [] }>();
const columns: readonly ApColumn[] = [
  { key: "when", label: "When", mono: true },
  { key: "kind", label: "Kind" },
  { key: "spacecraft", label: "Spacecraft" },
  { key: "arrived", label: "Arrived on" },
  { key: "detail", label: "Detail" },
];
const kindLine = (a: Anomaly) => {
  const cause = a.kind === "relay_origin_unavailable" ? null : causeWords(a.cause);
  return cause ? `${kindWords(a.kind)} · ${cause}` : kindWords(a.kind);
};
const craftTo = (a: Anomaly) =>
  a.spacecraft?.scid != null
    ? {
        name: "ops.spacecraft" as const,
        params: { scId: a.spacecraft.scid, tab: "investigate" as const },
      }
    : null;
</script>

<template>
  <ApPanel index="P2" title="Anomalies" flush>
    <ApRemote
      :state="pages.state.value"
      loading-label="Reading the anomalies…"
      @retry="pages.refetch"
    >
      <template #default="{ value }">
        <p
          v-if="pages.refreshError.value"
          role="status"
          class="m-0 border-b border-hairline px-4 py-2 text-sm text-caution-text"
        >
          Couldn't refresh the anomalies: {{ describeApiError(pages.refreshError.value) }}. Showing
          what was read before.
        </p>
        <p v-if="pages.pending.value" role="status" class="m-0 px-4 py-2 text-sm text-text-3">
          Updating…
        </p>
        <ApEmptyState
          v-if="value.items.length === 0"
          :headline="filtered ? 'No anomalies match these filters' : 'No anomalies in this window'"
        >
          <ApButton v-if="filtered" size="compact" @click="$emit('clear')">Clear filters</ApButton>
        </ApEmptyState>
        <template v-else>
          <ApTable
            :columns="columns"
            :rows="value.items"
            :row-key="(a) => a.id"
            caption="Protocol anomalies, newest first"
          >
            <template #cell-when="{ row }">{{
              formatAbsolute(new Date(row.recorded_at))
            }}</template>
            <template #cell-kind="{ row }">{{ kindLine(row) }}</template>
            <template #cell-spacecraft="{ row }">
              <RouterLink v-if="craftTo(row)" :to="craftTo(row) ?? {}" class="text-readout">{{
                anomalyCraft(row.spacecraft)
              }}</RouterLink>
              <template v-else>{{ anomalyCraft(row.spacecraft) }}</template>
            </template>
            <!-- ops.md: null when the evidence recorded no endpoint it arrived on. -->
            <template #cell-arrived="{ row }">{{
              row.source_endpoint ? endpointName(row.source_endpoint) : "Not recorded"
            }}</template>
            <template #cell-detail="{ row }">{{ detailWords(row) }}</template>
          </ApTable>
          <div
            class="flex flex-wrap items-center gap-3 border-t border-hairline px-4 py-2.5 text-sm text-text-3"
          >
            <span>{{ formatCount(value.items.length) }} shown</span>
            <ApButton
              size="compact"
              :disabled="pages.moreBusy.value || value.next === null"
              :disabled-reason="pages.moreBusy.value ? 'Loading…' : 'Every anomaly is shown'"
              @click="pages.more"
              >Load more</ApButton
            >
            <!-- It answers the person's own click: an alert, always mounted (a11y B6). -->
            <span role="alert" class="text-caution-text">{{
              pages.moreError.value
                ? `Couldn't load more: ${describeApiError(pages.moreError.value)}`
                : ""
            }}</span>
          </div>
        </template>
      </template>
    </ApRemote>
  </ApPanel>
</template>

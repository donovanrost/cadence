<script setup lang="ts">
import { computed } from "vue";
import { describeApiError, usePagedQuery, type MissionId } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import {
  ApEmptyState,
  ApPanel,
  ApRemote,
  ApTable,
  plural,
  type ApColumn,
  craftName,
  PagedMore,
} from "@/ui";
import { fetchRevisionSpacecraftPage, type RevisionSpacecraftKey } from "../api/index.ts";
import { usesText, versionText } from "../revisionSpacecraft.ts";

/**
 * #678: the spacecraft that use this catalog revision (their latest saved configuration names it,
 * or their active generation runs it), a page at a time, counted by the server. Read again when
 * the catalog, a configuration or an activation changes.
 */
const props = defineProps<{ missionId: MissionId; catalogRevisionId: string }>();
const key = computed<RevisionSpacecraftKey>(() => ({
  missionId: props.missionId,
  catalogRevisionId: props.catalogRevisionId,
}));
const pages = usePagedQuery(key, fetchRevisionSpacecraftPage, (row) => row.id);
useMissionInvalidation(
  computed(() => props.missionId),
  ["catalog", "configuration", "activations"],
  pages.refetch,
  { throttleMs: 5_000 },
);
const total = computed(() =>
  pages.state.value.status === "ready" ? pages.state.value.value.meta.total : null,
);
const columns: readonly ApColumn[] = [
  { key: "name", label: "Spacecraft" },
  { key: "uses", label: "Uses it in" },
  { key: "version", label: "Configuration", mono: true },
];
</script>

<template>
  <ApPanel
    index="F2"
    title="Spacecraft using it"
    :meta="total === null ? undefined : plural(total, 'spacecraft', 'spacecraft')"
    flush
  >
    <ApRemote
      :state="pages.state.value"
      loading-label="Loading the spacecraft…"
      @retry="pages.refetch"
    >
      <template #default="{ value: page }">
        <p
          v-if="pages.refreshError.value"
          role="status"
          class="m-0 px-4 py-2 text-sm text-caution-text"
        >
          Couldn't refresh the list: {{ describeApiError(pages.refreshError.value) }}. Showing what
          was read before.
        </p>
        <ApEmptyState
          v-if="page.items.length === 0"
          state="off"
          headline="No spacecraft use this revision"
          sentence="No spacecraft's saved configuration names it, and none runs it."
        />
        <ApTable
          v-else
          :columns="columns"
          :rows="page.items"
          :row-key="(r) => r.id"
          caption="Spacecraft using this catalog revision"
          :virtual="{ rowHeight: 41, above: 100 }"
        >
          <template #cell-name="{ row }">
            <RouterLink
              :to="{ name: 'setup.spacecraft.one', params: { spacecraftId: row.id } }"
              class="font-semibold text-readout no-underline hover:underline max-md:hit-44"
              >{{ craftName(row.name) }}</RouterLink
            >
            <span class="font-mono text-xs text-text-3"> SCID {{ row.scid ?? "not set" }}</span>
          </template>
          <template #cell-uses="{ row }">{{ usesText(row) }}</template>
          <template #cell-version="{ row }">{{ versionText(row) }}</template>
          <template #footer>
            <PagedMore
              class="border-t border-hairline px-4 py-2.5"
              :query="pages"
              :shown="page.items.length"
              :total="page.meta.total"
              :has-more="page.next !== null"
              end-reason="Every spacecraft is shown"
            />
          </template>
        </ApTable>
      </template>
    </ApRemote>
  </ApPanel>
</template>

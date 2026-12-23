<script setup lang="ts">
import { computed, ref, type ComponentPublicInstance } from "vue";
import { useRoute, useRouter } from "vue-router";
import { useMissionScope, useSmallScreen } from "@/shell/index.ts";
import { plural, ApButton, ApEmptyState, ApPageHeader, ApPanel, ApRemote, ApSegmented } from "@/ui";
import { useRemoteQuery } from "@/api/index.ts";
import OmittedNote from "@/api/OmittedNote.vue";
import { fetchProfiles } from "@/features/profiles/index.ts";
import type { FleetLayoutRow } from "./api.ts";
import TelemetryDegraded from "./TelemetryDegraded.vue";
import FleetFilters from "./FleetFilters.vue";
import FleetMatrix from "./FleetMatrix.vue";
import FleetStatStrip from "./FleetStatStrip.vue";
import FleetRowList from "./FleetRowList.vue";
import FleetTable from "./FleetTable.vue";
import {
  describeFilter,
  filterQuery,
  isFiltered,
  fleetQueryOf,
  matchesLayout,
  NO_FILTER,
  parseFilter,
  type FleetFilter,
} from "./filters.ts";
import { useFleetRoster } from "./useFleetRoster.ts";
import { useTableBox } from "./useTableBox.ts";

/** Fleet (OpsLists.md §Fleet): the filterable, accessible twin of the Now matrix. */
const scope = useMissionScope();
const route = useRoute();
const router = useRouter();
const missionId = computed(() => scope.value.mission.id);
/** A page of the worst-first fleet; Load more adds the next (rule 7: never the whole fleet in the table). */
const PAGE_SIZE = 50;

type View = "table" | "matrix";
const view = computed<View>(() => (route.query.view === "matrix" ? "matrix" : "table"));
const views = [
  { value: "table", label: "Table" },
  { value: "matrix", label: "Matrix" },
] as const;
const filter = computed(() => parseFilter(route.query));

/**
 * OpsLists.md › Fleet, option A: with room, the table panel fills to the bottom and is the one
 * vertical scroller (headings and Name stay). With under 360px for it, the screen scrolls
 * instead (option C). Phones get the row list and, like option C, the screen scrolls: the panel
 * takes its full height and is no pane of its own (#868; as a pane it shrank to the ~57px left
 * under the filters and showed one craft). The matrix keeps its layout.
 */
const screen = ref<HTMLElement | null>(null);
const panel = ref<ComponentPublicInstance | null>(null);
const small = useSmallScreen();
const tableView = computed(() => view.value === "table" && !small.value);
const phoneList = computed(() => view.value === "table" && small.value);
const boxed = useTableBox(screen, panel, tableView);
const screenClass = computed(() =>
  boxed.value
    ? ""
    : tableView.value || phoneList.value
      ? "overflow-auto"
      : "max-console:overflow-auto",
);
const panelClass = computed(() =>
  boxed.value
    ? "min-h-0 flex-1"
    : tableView.value || phoneList.value
      ? "flex-none"
      : "console:min-h-0 console:flex-1",
);

const go = (query: Parameters<typeof router.replace>[0]) =>
  router.replace(query).catch((error: unknown) => console.error("Navigation failed", error));
const setFilter = (next: FleetFilter) => go({ query: filterQuery(next, route.query) });
const setView = (next: View) =>
  go({ query: { ...route.query, view: next === "table" ? undefined : next } });

/** The server narrows and orders the page (`state`, `plane`, `profile`, `q`, `contact`). */
const query = computed(() => fleetQueryOf(filter.value));
const fleet = useFleetRoster(missionId, {
  query,
  pageSize: PAGE_SIZE,
  layout: () => view.value === "matrix",
});
/** The matrix dims what the filters leave out, over the layout it holds (R66: the row names its profile). */
const test = (sc: FleetLayoutRow) => matchesLayout(sc, filter.value);
const filtered = computed(() => isFiltered(filter.value));
const profiles = useRemoteQuery(missionId, (id, signal) => fetchProfiles(id, signal));
const profileOptions = computed(() =>
  profiles.state.value.status === "ready"
    ? profiles.state.value.value.map((p) => ({ id: p.id, name: p.name }))
    : [],
);
const profileName = (id: string) => profileOptions.value.find((p) => p.id === id)?.name ?? id;
const title = computed(() => {
  const s = fleet.state.value;
  if (s.status !== "ready") return "Fleet";
  const total = s.value.counts.total;
  const shown = s.value.matched;
  return shown === total
    ? plural(total, "spacecraft", "spacecraft")
    : `${shown} of ${plural(total, "spacecraft", "spacecraft")}`;
});
</script>

<template>
  <div ref="screen" class="flex min-h-0 flex-1 flex-col gap-3" :class="screenClass">
    <ApPageHeader :label="`${scope.mission.name} · fleet`" :title="title">
      <ApSegmented
        :model-value="view"
        :options="views"
        label="View"
        variant="tabs"
        @update:model-value="setView"
      />
    </ApPageHeader>
    <ApRemote :state="fleet.state.value" loading-label="LOADING FLEET…" @retry="fleet.refetch">
      <template #default="{ value }">
        <TelemetryDegraded :telemetry="value.telemetry" />
        <FleetFilters
          :filter="filter"
          :planes="value.planes"
          :profiles="profileOptions"
          @change="setFilter"
        />
        <FleetStatStrip
          :fleet="value"
          v-bind="
            filtered
              ? { matched: value.matchedCounts, filterWords: describeFilter(filter, profileName) }
              : {}
          "
        />
        <ApPanel
          ref="panel"
          index="F1"
          :title="view === 'table' ? 'Fleet table' : 'Fleet matrix'"
          :pane="!phoneList"
          flush
          :class="panelClass"
        >
          <template v-if="view === 'table'">
            <ApEmptyState
              v-if="value.matched === 0"
              :headline="`No spacecraft match ${describeFilter(filter, profileName)}`"
            >
              <ApButton size="compact" @click="setFilter(NO_FILTER)">Clear filters</ApButton>
            </ApEmptyState>
            <!-- One list for the viewport, never both: the phone's list renders a link per craft,
              and hidden with CSS on a desktop it still cost Fleet's first render at 1,000. -->
            <template v-else>
              <FleetRowList v-if="small" :rows="value.spacecraft" :total="value.matched" />
              <FleetTable v-else :boxed="boxed" :rows="value.spacecraft" :total="value.matched" />
              <div v-if="value.nextCursor !== null" class="flex-none p-3">
                <ApButton
                  size="compact"
                  :disabled="fleet.loadingMore.value"
                  @click="fleet.loadMore"
                >
                  {{
                    fleet.loadingMore.value
                      ? "Loading more spacecraft…"
                      : `Show more (${value.spacecraft.length} of ${value.matched})`
                  }}
                </ApButton>
              </div>
            </template>
          </template>
          <ApRemote
            v-else
            :state="fleet.layout.value"
            loading-label="LOADING LAYOUT…"
            @retry="fleet.refetch"
          >
            <template #default="{ value: layout }">
              <OmittedNote :list="layout.rows" noun="spacecraft" />
              <div class="p-4">
                <FleetMatrix
                  :spacecraft="layout.rows"
                  :selected-plane="filter.plane"
                  :matches="test"
                  :heard-at="fleet.heardAt"
                  no-plane-picker
                  @open="(sc) => go({ name: 'ops.spacecraft', params: { scId: sc.scid } })"
                  @select-plane="(plane) => setFilter({ ...filter, plane })"
                />
              </div>
            </template>
          </ApRemote>
        </ApPanel>
      </template>
    </ApRemote>
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, ref, watch } from "vue";
import { useRoute } from "vue-router";
import { describeApiError } from "@/api/index.ts";
import { useMissionScope, useSmallScreen } from "@/shell/index.ts";
import {
  ApButton,
  ApCallout,
  ApEmptyState,
  ApPageHeader,
  ApPanel,
  ApSheet,
  ApTabLinks,
  formatCount,
  useActed,
  useNow,
} from "@/ui";
import { contactsSections } from "../sections.ts";
import { useSelectedPass } from "../useSelectedPass.ts";
import type { Pass } from "../api.ts";
import { HAND_STARTED_LISTED, stepWeek } from "./history.ts";
import { useHistory } from "./useHistory.ts";
import { useHistoryLookups } from "./useHistoryLookups.ts";
import HistoryWeekNav from "./HistoryWeekNav.vue";
import HistoryFilters from "./HistoryFilters.vue";
import HistoryTable from "./HistoryTable.vue";
import HistoryDrawer from "./HistoryDrawer.vue";
import {
  announceText,
  countMeta,
  drawerTitle,
  emptyText,
  rowCounts,
  stationName,
} from "./words.ts";

/**
 * Contacts › History (§11c(C) A12, ux U78, #907): passes whose window has started, a week at a
 * time, newest first, a page at a time (Load more). A row opens the drawer on `?contact=`: an aside
 * from 1100px, else a sheet (§9).
 */
const scope = useMissionScope();
const route = useRoute();
const now = useNow();
const missionId = computed(() => scope.value.mission.id);
const h = useHistory(missionId, now);
const look = useHistoryLookups(missionId, h.query);

/** U78 widths: the id columns and the aside from 1100 (the console breakpoint). */
const small = useSmallScreen();
const wideQuery =
  typeof window.matchMedia === "function" ? window.matchMedia("(min-width: 68.75rem)") : null;
const wide = ref(wideQuery?.matches ?? true);
const onWide = (e: MediaQueryListEvent) => (wide.value = e.matches);
wideQuery?.addEventListener("change", onWide);
onBeforeUnmount(() => wideQuery?.removeEventListener("change", onWide));
const width = computed(() => (small.value ? "phone" : wide.value ? "wide" : "mid"));

/** The drawer shows only what the URL names: History has no 'next AOS' default (fe-ops). */
const selectedId = computed(() => h.query.value.contact);
const noDefault = computed<readonly Pass[]>(() => []);
const pick = useSelectedPass(missionId, h.passes, noDefault, selectedId, look.byId, now);
const sheet = ref<InstanceType<typeof ApSheet> | null>(null);
const shownRow = computed(() => pick.selected.value ?? pick.handStarted.value);
// A row named by another id (a Timeline link) keys on its own id and shows its week.
watch(shownRow, (r) => {
  if (!r) return;
  if (r.id !== selectedId.value) void h.go({ contact: r.id });
  else if (route.query.week === undefined && !h.rows.value.some((x) => x.id === r.id)) {
    void h.go({ week: h.weekOf(r) });
  }
});
watch(
  [selectedId, wide],
  ([id, w]) => {
    if (id !== null && !w) sheet.value?.open();
  },
  { flush: "post" },
);

const state = computed(() => h.pages.state.value);
const ready = computed(() => state.value.status === "ready");
/** B6 (#276): a ledger that fails after a week, filter or Try again is an alert; on load, polite. */
const ledgerActed = useActed(ready);
const go = ledgerActed.after(h.go);
/** The whole filtered week's counts (#907), never the rows loaded so far. */
const counts = computed(() => (h.counts.value ? rowCounts(h.counts.value) : null));
const total = computed(() => h.counts.value?.counts.total ?? 0);
const meta = computed(() => (counts.value ? countMeta(counts.value.passes) : undefined));
const announce = computed(() =>
  counts.value ? announceText(h.span.value, now.value.getTime(), counts.value) : "",
);
const filtered = computed(
  () =>
    h.query.value.spacecraftId !== null ||
    h.query.value.station !== null ||
    h.query.value.states.length > 0,
);
const older = computed(() => stepWeek(h.query.value.week, -1, now.value.getTime()) ?? undefined);
const sheetTitle = computed(() => {
  const hs = pick.handStarted.value;
  if (hs) return drawerTitle("record", look.spacecraftName(hs), null);
  const p = pick.selected.value;
  return drawerTitle("pass", p ? look.spacecraftName(p) : null, p ? stationName(p.station) : null);
});
const clear = () => go({ spacecraft: undefined, station: undefined, state: undefined });
</script>

<template>
  <div class="flex min-h-0 flex-1 flex-col gap-3 max-console:overflow-auto">
    <ApPageHeader label="Ground network" title="Contacts">
      <p v-if="meta" class="m-0 font-mono text-sm text-text-3 uppercase">{{ meta }}</p>
    </ApPageHeader>
    <ApTabLinks :links="contactsSections" active="history" label="Contacts sections" />
    <HistoryWeekNav
      :week="h.query.value.week"
      :span="h.span.value"
      :now="now.getTime()"
      @week="(w) => go({ week: w })"
    />
    <HistoryFilters
      :query="h.query.value"
      :spacecraft="look.spacecraftOptions.value"
      :stations="look.stationOptions.value"
      :names="look.names.value"
      :counts="counts"
      :history="h.counts.value?.history ?? null"
      @filter="go"
    />
    <p role="status" class="sr-only">{{ announce }}</p>
    <div
      class="grid grid-cols-1 gap-3 console:min-h-0 console:flex-1"
      :class="wide && selectedId !== null ? 'console:grid-cols-[minmax(0,1fr)_360px]' : ''"
    >
      <ApPanel title="Contact history" pane flush>
        <p
          v-if="state.status === 'loading'"
          role="status"
          class="m-0 px-4 py-3 font-mono text-sm text-text-4"
        >
          LOADING…
        </p>
        <ApCallout
          v-else-if="state.status === 'failed'"
          tone="caution"
          :role="ledgerActed.role.value"
        >
          Contact history couldn't load.
          <template #action
            ><ApButton size="compact" @click="ledgerActed.after(h.pages.refetch)()"
              >Try again</ApButton
            ></template
          >
        </ApCallout>
        <ApEmptyState
          v-else-if="h.rows.value.length === 0"
          :headline="emptyText(h.span.value, now.getTime(), look.names.value)"
        >
          <ApButton v-if="filtered" size="compact" @click="clear">Clear filters</ApButton>
          <ApButton v-else size="compact" @click="go({ week: older })">‹ Older week</ApButton>
        </ApEmptyState>
        <template v-else>
          <p
            v-if="h.pages.refreshError.value"
            role="status"
            class="m-0 border-b border-hairline px-4 py-2 text-sm text-caution-text"
          >
            Couldn't refresh the history: {{ describeApiError(h.pages.refreshError.value) }}.
            Showing what was read before.
          </p>
          <p v-if="h.pages.pending.value" role="status" class="m-0 px-4 py-2 text-sm text-text-3">
            Updating…
          </p>
          <HistoryTable
            :rows="h.rows.value"
            :width="width"
            :selected-id="selectedId"
            :caption="`Contact history. ${announce}`"
            :spacecraft-name="look.spacecraftName"
          />
          <div
            class="flex flex-wrap items-center gap-3 border-t border-hairline px-4 py-2.5 text-sm text-text-3"
          >
            <span>{{ formatCount(h.rows.value.length) }} of {{ formatCount(total) }} shown</span>
            <ApButton
              size="compact"
              :disabled="
                h.pages.moreBusy.value || state.status !== 'ready' || state.value.next === null
              "
              :disabled-reason="h.pages.moreBusy.value ? 'Loading…' : 'Every row is shown'"
              @click="h.pages.more"
              >Load more</ApButton
            >
            <!-- It answers the person's own click: an alert, always mounted (a11y B6). -->
            <span role="alert" class="text-caution-text">{{
              h.pages.moreError.value
                ? `Couldn't load more: ${describeApiError(h.pages.moreError.value)}`
                : ""
            }}</span>
          </div>
        </template>
        <p v-if="!HAND_STARTED_LISTED" class="m-0 px-4 py-2 text-sm text-text-3">
          Booked passes only. Contacts started by hand show in
          <RouterLink
            :to="{ name: 'ops.timeline', query: { kind: 'contact' } }"
            class="text-readout"
            >Timeline</RouterLink
          >.
        </p>
      </ApPanel>
      <aside v-if="wide && selectedId !== null" class="flex min-h-0 flex-col">
        <HistoryDrawer
          :mission-id="missionId"
          :pass="pick.selected.value"
          :hand-started="pick.handStarted.value"
          :loading="pick.loading.value"
          :missing="pick.missing.value"
          :failed="pick.failed.value"
          :failed-why="pick.failedWhy.value"
          :spacecraft="pick.spacecraft.value"
          @changed="pick.refetch"
        />
      </aside>
    </div>
    <ApSheet
      v-if="!wide"
      ref="sheet"
      :title="sheetTitle"
      placement="side"
      @closed="h.go({ contact: undefined })"
    >
      <HistoryDrawer
        :mission-id="missionId"
        :pass="pick.selected.value"
        :hand-started="pick.handStarted.value"
        :loading="pick.loading.value"
        :missing="pick.missing.value"
        :failed="pick.failed.value"
        :failed-why="pick.failedWhy.value"
        :spacecraft="pick.spacecraft.value"
        @changed="pick.refetch"
      />
    </ApSheet>
  </div>
</template>

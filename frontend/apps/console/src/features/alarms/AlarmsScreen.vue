<script setup lang="ts">
import { pointIdParam, spacecraftIdParam } from "@/api/index.ts";
import type { PointId } from "@/api/index.ts";
import { computed, nextTick, ref } from "vue";
import { RouterLink, useRoute, useRouter, type RouteLocationRaw } from "vue-router";
import { useFleetPosture, useMissionScope, useSmallScreen } from "@/shell/index.ts";
import {
  plural,
  ApButton,
  ApCallout,
  ApEmptyState,
  ApPageHeader,
  ApPanel,
  ApRemote,
  ApTabLinks,
  PagedMore,
  PagedTailAge,
} from "@/ui";
import { useCoarseNow, useSpacecraftNames } from "@/features/fleet/index.ts";
import AlarmRowList from "./AlarmRowList.vue";
import AlarmTable from "./AlarmTable.vue";
import ByPointPanel from "./ByPointPanel.vue";
import {
  ALARM_TABS,
  alarmRows,
  byPoint,
  groupAlarmRows,
  lastChangeLine,
  lastClearedLine,
  tabCounts,
  type AlarmTab,
} from "./list.ts";
import { useActiveEpisodes, useClearedEpisodes } from "./useAlarms.ts";
import AlarmFilters from "./AlarmFilters.vue";
import {
  craftInSentence,
  filtered,
  filteredEmpty,
  matches,
  scidsOf,
  shownLine,
  spacecraftOptions,
  type FleetNames,
} from "./filters.ts";
import { useAlarmFilters } from "./useAlarmFilters.ts";

/**
 * Alarms (OpsLists.md §Alarms) on alarm episodes: "What's out of limits right now, and who has it?"
 * Tabs New · Acknowledged · Cleared (24 h) live in the URL (?tab=), the point filter too.
 */
const scope = useMissionScope();
const route = useRoute();
const router = useRouter();
/**
 * Alarm rows depend on the clock only through the 24 h window of the Cleared tab and the day a
 * line names, so a minute is enough: the 1 Hz tick (which AlarmAge and the contact cell read
 * themselves) never rebuilds the list (QA-2408).
 */
const coarse = useCoarseNow(60_000);
const clock = computed(() => new Date(coarse.value));
const small = useSmallScreen();
const missionId = computed(() => scope.value.mission.id);

const tab = computed<AlarmTab>(() => {
  const t = route.query.tab;
  return typeof t === "string" && (ALARM_TABS as readonly string[]).includes(t)
    ? (t as AlarmTab)
    : "new";
});
/** ux U69 A6: spacecraft + severity, in the URL, applied to the one read (counts need it all). */
const { filters, setFilter, clearFilters } = useAlarmFilters();
const active = useActiveEpisodes(missionId);
const cleared = useClearedEpisodes(
  missionId,
  // Also read when nothing is active: the empty state names the last clear.
  computed(
    () =>
      tab.value === "cleared" ||
      (active.state.value.status === "ready" && active.state.value.value.meta.summary.active === 0),
  ),
);
const shown = computed(() => (tab.value === "cleared" ? cleared.state.value : active.state.value));

const point = computed(() =>
  typeof route.query.point === "string" ? pointIdParam(route.query.point) : null,
);
function selectPoint(pointId: PointId | null) {
  const { point: _drop, ...rest } = route.query;
  router
    .replace({ query: pointId === null ? rest : { ...rest, point: pointId } })
    .catch((e: unknown) => console.error("Navigation failed", e));
}

/**
 * The craft the filter names, when no loaded alarm is on it (one id, the names read; every other
 * name comes with its episode, QA-5003).
 */
const filterNames = useSpacecraftNames(missionId, () => {
  const id = spacecraftIdParam(filters.value.spacecraftId ?? undefined);
  return id === null ? [] : [id];
});
/** Ground limits off, from the shell's /counts posture (#847), not the fleet read's envelope. */
const posture = useFleetPosture();
const limitsOff = computed(() => posture.value?.limits_configured === false);
const counts = computed(() =>
  active.state.value.status === "ready"
    ? tabCounts(
        active.state.value.value.items,
        cleared.state.value.status === "ready" ? cleared.state.value.value.items : null,
        clock.value,
      )
    : null,
);
const headline = computed(() => {
  const s = active.state.value;
  if (s.status !== "ready") return "Alarms";
  if (s.value.meta.summary.active === 0)
    return limitsOff.value ? "Ground limits off" : "No active alarms";
  const fresh = s.value.items.filter((e) => e.status === "new").length;
  return `${plural(s.value.meta.summary.active, "alarm")} active · ${fresh} new`;
});
const tabs = computed(() =>
  ALARM_TABS.map((key) => {
    const count = counts.value?.[key] ?? null;
    return {
      key,
      label: key === "cleared" ? "Cleared · 24 h" : key[0]?.toUpperCase() + key.slice(1),
      to: { query: { ...route.query, tab: key === "new" ? undefined : key } },
      ...(count === null ? {} : { count }),
    };
  }),
);
/** Expanded group headers (identical point + condition), by key. Grouping is off under a point filter. */
const expanded = ref<ReadonlySet<string>>(new Set());
function toggle(key: string) {
  const next = new Set(expanded.value);
  if (!next.delete(key)) next.add(key);
  expanded.value = next;
}
type Episodes = Parameters<typeof alarmRows>[0];
/** The tab's rows under the point filter, before the filter row. */
const tabRows = (episodes: Episodes) => alarmRows(episodes, tab.value, point.value, clock.value);
/** The loaded episodes of the tab being shown (the read's items, or none until it is ready). */
const items = computed(() => (shown.value.status === "ready" ? shown.value.value.items : []));
/** The rows on screen: one list per change of the data, the filters, the tab or the minute. */
const rows = computed(() => {
  const list = tabRows(items.value.filter((e) => matches(e, filters.value)));
  return point.value === null ? groupAlarmRows(list, expanded.value) : list;
});
/**
 * U25 and U20 (ux's ruling on #652): a craft's name comes with its episode (and the last change).
 * Ready: its name, or "an unknown spacecraft"; loading: the line waits. Never the internal id.
 */
const fleetNames = computed<FleetNames>(() => {
  if (shown.value.status !== "ready") return { state: "loading" };
  const names = new Map<string, string>();
  for (const list of [active.state.value, cleared.state.value]) {
    if (list.status !== "ready") continue;
    for (const e of list.value.items)
      if (e.spacecraft?.name) names.set(e.spacecraft.id, e.spacecraft.name);
    const change = list.value.meta.summary.latest_change?.spacecraft;
    if (change?.name) names.set(change.id, change.name);
  }
  const filterId = filters.value.spacecraftId;
  if (filterId) {
    const known = filterNames.nameOf(filterId);
    if (known?.name) names.set(filterId, known.name);
    else if (filterNames.state.value.status === "loading") return { state: "loading" };
  }
  return { state: "ready", names };
});
const scids = computed(() =>
  shown.value.status === "ready" ? scidsOf(shown.value.value.items) : new Map<string, number>(),
);
const nameOf = (id: string) => craftInSentence(id, scids.value.get(id) ?? null, fleetNames.value);
/** Picker: spacecraft with alarms in this tab (severity applied), each with its count. */
const options = computed(() =>
  spacecraftOptions(
    tabRows(items.value.filter((e) => matches(e, { ...filters.value, spacecraftId: null }))).map(
      (r) => r.episode,
    ),
    filters.value.spacecraftId,
    fleetNames.value,
  ),
);
/** Only read (so only built) while a filter is on. */
const shownText = computed(() =>
  shownLine(
    tabRows(items.value.filter((e) => matches(e, filters.value))).length,
    tabRows(items.value).length,
    items.value.length,
    shown.value.status === "ready" && shown.value.value.next !== null,
  ),
);
/** Active episodes per point (the By point panel). */
const points = computed(() =>
  active.state.value.status === "ready" ? byPoint(active.state.value.value.items) : [],
);
/** ux U72: Load more appends the next page; focus goes to the first new row's link. */
const list = ref<HTMLElement | null>(null);
async function loadMore() {
  // The list is windowed (R95): the first new row is found by its index, and is rendered when it
  // sits within the window's overscan of the viewport (it is the row above Load more).
  const before = rows.value.length;
  await (tab.value === "cleared" ? cleared : active).more();
  await nextTick();
  list.value
    ?.querySelector(`[data-row-index="${before}"], tr[aria-rowindex="${before + 2}"]`)
    ?.querySelector<HTMLElement>("a")
    ?.focus();
}
/** ux U69 A6: the header's newest change, mission-wide (filters don't change it). */
const lastChange = computed(() =>
  active.state.value.status === "ready"
    ? lastChangeLine(active.state.value.value.meta.summary.latest_change, nameOf, clock.value)
    : null,
);
/** ux U71 A12: the sentence links to its episode in Investigate (needs the spacecraft's SCID). */
const lastChangeTo = computed<RouteLocationRaw | null>(() => {
  const s = active.state.value;
  const c = s.status === "ready" ? s.value.meta.summary.latest_change : null;
  const sc = c?.spacecraft ?? null;
  const scid = sc?.scid ?? null;
  return c && scid !== null
    ? {
        name: "ops.spacecraft",
        params: { scId: scid, tab: "investigate" },
        query: { alarm: c.episode_id },
      }
    : null;
});
/** OpsLists §Alarms empty: "No active alarms. Last cleared 01:12Z on EARENDIL-047." */
const lastCleared = computed(() =>
  cleared.state.value.status === "ready"
    ? lastClearedLine(cleared.state.value.value.items, clock.value)
    : null,
);
const empty = computed(() =>
  tab.value === "cleared"
    ? "Nothing cleared in the last 24 h."
    : tab.value === "acknowledged"
      ? "No acknowledged alarms."
      : "No unacknowledged alarms.",
);
</script>

<template>
  <div class="flex min-h-0 flex-1 flex-col gap-3 max-console:overflow-auto">
    <ApPageHeader :label="`${scope.mission.name} · alarms`" :title="headline">
      <template v-if="lastChange" #subtitle>
        <RouterLink
          v-if="lastChangeTo"
          :to="lastChangeTo"
          class="font-mono text-sm text-text-3 hover:text-readout"
          >{{ lastChange }}</RouterLink
        >
        <span v-else class="font-mono text-sm text-text-3">{{ lastChange }}</span>
      </template>
    </ApPageHeader>
    <ApCallout v-if="limitsOff" tone="off">
      Ground limits aren't configured on this mission, so only live catalog alarms appear.
      <template #action
        ><ApButton size="compact" :to="{ name: 'setup.apps' }">Set up</ApButton></template
      >
    </ApCallout>
    <ApTabLinks :links="tabs" :active="tab" label="Alarm status" />
    <AlarmFilters
      :options="options"
      :spacecraft-id="filters.spacecraftId"
      :severities="filters.severities"
      @spacecraft="(id) => setFilter('sc', id)"
      @severities="(s) => setFilter('severity', s.join(',') || null)"
      @clear="clearFilters"
    />
    <div
      class="grid grid-cols-1 gap-3 console:min-h-0 console:flex-1 console:grid-cols-[minmax(0,1fr)_340px]"
    >
      <ApPanel
        index="L1"
        title="Alarm table"
        :meta="point ? `filtered: ${point}` : undefined"
        pane
        flush
      >
        <ApRemote
          :state="shown"
          loading-label="LOADING ALARMS…"
          @retry="tab === 'cleared' ? cleared.refetch() : active.refetch()"
        >
          <template #default="{ value }">
            <ApCallout
              v-if="
                tab === 'new' &&
                point === null &&
                !filtered(filters) &&
                value.meta.summary.active === 0
              "
              tone="nominal"
            >
              No active alarms.{{ lastCleared ? ` ${lastCleared}` : "" }}
            </ApCallout>
            <!-- ux on #652: the headline names a craft, so it waits while the fleet read loads. -->
            <template v-else-if="rows.length === 0 && filtered(filters)">
              <ApEmptyState
                v-if="filteredEmpty(filters, nameOf) !== null"
                :headline="filteredEmpty(filters, nameOf) ?? ''"
              >
                <ApButton size="compact" @click="clearFilters">Clear filters</ApButton>
              </ApEmptyState>
            </template>
            <ApEmptyState v-else-if="rows.length === 0" :headline="empty" />
            <template v-else>
              <p
                v-if="filtered(filters)"
                class="m-0 border-b border-hairline px-4 py-2 font-mono text-xs text-text-3 uppercase"
              >
                {{ shownText }}
              </p>
              <div ref="list">
                <!-- One list for the viewport, never both hidden by CSS (the Fleet screen's rule). -->
                <AlarmRowList v-if="small" :rows="rows" @toggle="toggle" />
                <AlarmTable v-else :rows="rows" @toggle="toggle" />
              </div>
              <PagedTailAge
                class="border-t border-hairline px-4 py-2"
                :tail-read-at="value.tailReadAt ?? null"
              />
              <!-- ux U72: Load more only while there's a next page (A6d cursor). -->
              <PagedMore
                v-if="value.next"
                class="border-t border-hairline px-4 py-2"
                :query="tab === 'cleared' ? cleared : active"
                :has-more="true"
                :load="loadMore"
                noun="alarms"
              />
            </template>
          </template>
        </ApRemote>
      </ApPanel>
      <ByPointPanel
        v-if="active.state.value.status === 'ready'"
        :points="points"
        :selected="point"
        @select="selectPoint"
      />
    </div>
  </div>
</template>

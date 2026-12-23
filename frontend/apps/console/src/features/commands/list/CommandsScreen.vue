<script setup lang="ts">
import { computed, nextTick, ref } from "vue";
import { useRoute, useRouter, type LocationQuery } from "vue-router";
import { spacecraftIdParam, useRemoteQuery } from "@/api/index.ts";
import { useMissionScope } from "@/shell/index.ts";
import {
  ApButton,
  ApCallout,
  ApEmptyState,
  ApPageHeader,
  ApPanel,
  ApRemote,
  ApTabLinks,
  PagedMore,
  PagedTailAge,
  formatClock,
} from "@/ui";
import { useConnection } from "@/live/index.ts";
import { describeApiError } from "@/api/index.ts";
import { useSpacecraftNames } from "@/features/fleet/index.ts";
import { useCommandAccess } from "../access.ts";
import CommandFilters from "./CommandFilters.vue";
import { emptyLine, filtered, filtersOf, resultLine, withFilter } from "./filters.ts";
import { useGroupPages } from "./useGroupPages.ts";
import { usePeopleNames } from "../groups/usePeopleNames.ts";
import { useStationCodes } from "@/features/contacts/useStationCodes.ts";
import { fetchComposeDraft } from "../api.ts";
import { savedWhen } from "../compose/useComposeDraft.ts";
import CommandTable from "./CommandTable.vue";
import { COMMAND_TABS, TAB_LABELS, emptyTabLine, headlineOf, tabFromQuery } from "./list.ts";

/** Commands (IA rail 04): requests grouped by state; `?awaiting=me` is the GO-poll entry. */
const scope = useMissionScope();
const route = useRoute();
const access = useCommandAccess();
const missionId = computed(() => scope.value.mission.id);
const router = useRouter();
/** ux U72: search, target and state go to the server; the pages follow its cursor. */
const filters = computed(() => filtersOf(route.query));
const isFiltered = computed(() => filtered(filters.value));
const tab = computed(() => tabFromQuery(route.query));
/** The server's tab filter; a search shows the server's order across every tab, so none. */
const groups = useGroupPages(
  missionId,
  filters,
  computed(() => (isFiltered.value ? null : tab.value)),
);
const connection = useConnection();
const rows = computed(() =>
  groups.state.value.status === "ready" ? groups.state.value.value.items : [],
);
const go = (query: LocationQuery) =>
  router.replace({ query }).catch((e: unknown) => console.error("Navigation failed", e));
const setFilter = (key: "q" | "target" | "stage", value: string | null) =>
  go(withFilter(route.query, key, value));
function clearFilters() {
  const { q: _q, target: _t, stage: _s, withdrawn_revision: _w, ...rest } = route.query;
  return go(rest);
}
/** The target filter's craft, named for the result sentence (a lookup by id, never the fleet). */
const names = useSpacecraftNames(missionId, () => {
  const id = spacecraftIdParam(filters.value.target ?? undefined);
  return id === null ? [] : [id];
});
const nameOfSc = (id: string) => {
  const found = spacecraftIdParam(id);
  return (found === null ? null : names.nameOf(found)?.name) ?? "that spacecraft";
};
/** a11y B6 (#243): the filtered result, for the always-present status line. */
const resultSaid = computed(() => {
  const s = groups.state.value;
  return isFiltered.value && s.status === "ready"
    ? resultLine(filters.value, rows.value.length, s.value.next !== null, nameOfSc)
    : "";
});
/** ux U72: after Load more, focus goes to the first new row's link. */
const list = ref<HTMLElement | null>(null);
async function loadMore() {
  const known = new Set(rows.value.map((r) => r.id));
  await groups.more();
  const id = rows.value.find((r) => !known.has(r.id))?.id;
  if (!id) return;
  await nextTick();
  list.value?.querySelector<HTMLElement>(`a[href*="${CSS.escape(id)}"]`)?.focus();
}
const stations = useStationCodes(missionId);
const nameOf = usePeopleNames();
/** The author's Compose draft (ux 36cca988): `Your draft · saved 02:44Z · Resume`. */
const draftQuery = useRemoteQuery(
  computed(() => (access.value.request ? missionId.value : null)),
  (m, signal) => fetchComposeDraft(m, signal),
);
const savedDraft = computed(() =>
  draftQuery.state.value.status === "ready" ? draftQuery.state.value.value : null,
);

/**
 * The server's counts of every tab, for what is shown now: none while a search is set, a read is
 * still on its way, or the last refresh failed (the rows are older than the counts claim).
 */
const counts = computed(() => {
  const s = groups.state.value;
  return s.status === "ready" && !isFiltered.value && groups.refreshError.value === null
    ? s.value.meta
    : null;
});
/** Said as fact (headline, "Nothing awaits your GO") only from counts read while the link is live. */
const settled = computed(() => (connection.value === "live" ? counts.value : null));
const readAt = computed(() => {
  const s = groups.state.value;
  return s.status === "ready" ? s.receivedAt : null;
});
const tabs = computed(() =>
  COMMAND_TABS.map((key) => {
    const { awaiting: _a, tab: _t, ...rest } = route.query;
    const count = counts.value?.[key] ?? null;
    return {
      key,
      label: TAB_LABELS[key],
      to: {
        query:
          key === "awaiting"
            ? { ...rest, awaiting: "me" }
            : key === "pending"
              ? rest
              : { ...rest, tab: key },
      },
      ...(count === null ? {} : { count }),
    };
  }),
);
const headline = computed(() => headlineOf(settled.value));
</script>

<template>
  <div class="flex min-h-0 flex-1 flex-col gap-3 max-console:overflow-auto">
    <ApPageHeader :label="`${scope.mission.name} · commands`" :title="headline">
      <ApButton v-if="access.request" size="compact" :to="{ name: 'ops.commands.new' }"
        >New command request</ApButton
      >
    </ApPageHeader>
    <CommandFilters
      :filters="filters"
      @q="(q) => setFilter('q', q)"
      @target="(id) => setFilter('target', id)"
      @stages="(st) => setFilter('stage', st.join(',') || null)"
      @clear="clearFilters"
    />
    <!-- a11y B6 (#243): the result is said from a line that's always there (the visible one remounts
         with each filter, and a live region inserted with its text often isn't read). -->
    <p class="sr-only" role="status">{{ resultSaid }}</p>
    <!-- ux U69 A5a / U72: while filtered, the tabs give way to one line naming the result. -->
    <p
      v-if="isFiltered && groups.state.value.status === 'ready'"
      aria-hidden="true"
      class="m-0 font-mono text-sm text-text-2"
    >
      {{ resultLine(filters, rows.length, groups.state.value.value.next !== null, nameOfSc) }}
    </p>
    <ApTabLinks v-else-if="!isFiltered" :links="tabs" :active="tab" label="Request state" />
    <ApCallout v-if="connection !== 'live' && readAt" tone="stale" class="flex-none">
      Live updates aren't connected. These requests were read at {{ formatClock(readAt) }}Z.
    </ApCallout>
    <ApPanel index="L1" title="Requests" pane flush>
      <div
        v-if="savedDraft"
        class="flex items-center justify-between gap-3 border-b border-hairline px-4 py-2.5"
      >
        <span class="font-mono text-sm text-readout"
          >Your draft · saved {{ savedWhen(savedDraft.saved_at) }}</span
        >
        <ApButton size="compact" :to="{ name: 'ops.commands.new', query: { draft: 'resume' } }"
          >Resume</ApButton
        >
      </div>
      <ApRemote
        :state="groups.state.value"
        loading-label="LOADING REQUESTS…"
        @retry="groups.refetch"
      >
        <template #default="{ value }">
          <p
            v-if="groups.refreshError.value"
            role="status"
            class="m-0 border-b border-hairline px-4 py-2 text-sm text-caution-text"
          >
            Couldn't refresh the requests: {{ describeApiError(groups.refreshError.value) }}.
            Showing what was read before.
          </p>
          <ApEmptyState
            v-if="isFiltered && value.items.length === 0"
            :headline="emptyLine(filters, nameOfSc)"
          >
            <ApButton size="compact" @click="clearFilters">Clear filters</ApButton>
          </ApEmptyState>
          <ApEmptyState
            v-else-if="value.items.length === 0"
            :headline="emptyTabLine(tab, settled)"
          />
          <div v-else ref="list">
            <CommandTable :rows="value.items" :name-of="nameOf" :stations="stations" />
          </div>
          <PagedTailAge
            class="border-t border-hairline px-4 py-2"
            :tail-read-at="value.tailReadAt"
          />
          <!-- ux U72: only while there's a next page; it disappears at the end. -->
          <PagedMore
            v-if="value.next"
            class="border-t border-hairline px-4 py-2"
            :query="groups"
            :has-more="true"
            :load="loadMore"
          />
        </template>
      </ApRemote>
    </ApPanel>
  </div>
</template>

<script setup lang="ts">
import { computed } from "vue";
import { useRoute } from "vue-router";
import { usePagedQuery } from "@/api";
import { useMissionScope } from "@/shell";
import { ApBreadcrumb, ApPageHeader, ApRemote, ApTag, PagedMore, type ApCrumb } from "@/ui";
import EntryList from "./EntryList.vue";
import RecordLine from "./RecordLine.vue";
import { revisionHeader } from "./revision-record.ts";
import RollbackPanel from "./RollbackPanel.vue";
import { useConfigState } from "./useConfigState.ts";
import { fetchRevisionPage } from "./api/index.ts";

/**
 * Setup › Revisions › rN (Changes.md §4). Rollback (#49): on the live revision, roll back to the
 * one before it (undo); on an older one, roll back to it. Needs config.rollback.
 */
const route = useRoute("setup.revision");
const scope = useMissionScope();
const revision = computed(() => {
  const raw = route.params.revision;
  const n = typeof raw === "string" && /^\d+$/.test(raw) ? Number(raw) : null;
  return n !== null && n >= 1 ? n : null;
});
const key = computed(() =>
  revision.value === null ? null : { missionId: scope.value.mission.id, revision: revision.value },
);
const entries = usePagedQuery(key, fetchRevisionPage, (e) => `${e.kind}:${e.entity_id ?? ""}`);
const { state, refetch } = entries;
const config = useConfigState(scope.value.mission.id);
const rollback = computed(() => {
  const c = config.state.value;
  const n = revision.value;
  if (c.status !== "ready" || n === null || !c.value.permissions.has("config.rollback"))
    return null;
  const head = c.value.head.revision;
  const to = n === head ? n - 1 : n < head ? n : null;
  return to !== null && to >= 1 ? { to, staged: c.value.change_set?.staged_count ?? 0 } : null;
});
const crumbs = computed((): readonly ApCrumb[] => [
  { label: "Revisions", to: { name: "setup.revisions" } },
  revision.value === null ? { label: "Unknown" } : { label: `r${revision.value}`, literal: true },
]);
</script>

<template>
  <div class="mx-auto flex w-full max-w-[1400px] flex-col gap-4">
    <ApBreadcrumb :crumbs="crumbs" />
    <ApPageHeader :title="revision === null ? 'Revision' : `r${revision}`" size="reading">
      <template v-if="revision !== null" #title
        ><span class="font-mono normal-case">r{{ revision }}</span></template
      >
      <template v-if="state.status === 'ready' && state.value.meta.live" #status
        ><ApTag state="live" label="Live"
      /></template>
      <template v-if="state.status === 'ready'" #subtitle>
        <span class="text-md text-text-3">
          <RecordLine :parts="revisionHeader(state.value.meta)" /><template
            v-if="state.value.meta.reason"
          >
            · “{{ state.value.meta.reason }}”</template
          >
        </span>
      </template>
    </ApPageHeader>
    <ApRemote :state="state" loading-label="Loading revision…" @retry="refetch">
      <template #default="{ value }">
        <EntryList :entries="value.items" :total="value.meta.entry_total" />
        <PagedMore
          :query="entries"
          :shown="value.items.length"
          :total="value.meta.entry_total"
          :has-more="value.next !== null"
          noun="change"
          end-reason="No more changes"
        />
      </template>
    </ApRemote>
    <!-- After the entries: the panel is below them, so it must not be drawn before they are (QA-2002). -->
    <RollbackPanel
      v-if="rollback && state.status !== 'loading'"
      :key="rollback.to"
      :mission-id="scope.mission.id"
      :to="rollback.to"
      :staged-count="rollback.staged"
    />
  </div>
</template>

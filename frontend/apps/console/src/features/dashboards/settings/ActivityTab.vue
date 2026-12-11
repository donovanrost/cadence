<script setup lang="ts">
import { nextTick } from "vue";
import { usePagedQuery, type PageFetcher } from "@/api";
import { ApEmptyState, ApPanel, ApRemote, PagedMore, formatShort, refocusFirst } from "@/ui";
import { fetchActivity, type ActivityEvent, type SettingsKey } from "./api.ts";
import { activityText } from "./present.ts";

/** Activity (ux): save, restore, archive, share, export, with actor and time; newest first. */
const props = defineProps<{ settingsKey: SettingsKey }>();
const fetchPage: PageFetcher<SettingsKey, ActivityEvent, null> = async (key, cursor, signal) => {
  const r = await fetchActivity({ ...key, before: cursor }, signal);
  if (!r.ok) return r;
  return { ok: true, value: { items: r.value.events, next: r.value.next, meta: null } };
};
const activity = usePagedQuery(
  () => props.settingsKey,
  fetchPage,
  (e) => e.id,
);

/** A5: the last page takes Load more away; focus goes to the first event it loaded. */
async function loadMore() {
  const s = activity.state.value;
  const seen = new Set(s.status === "ready" ? s.value.items.map((e) => e.id) : []);
  await activity.more();
  await nextTick();
  const after = activity.state.value;
  const firstNew = after.status === "ready" ? after.value.items.find((e) => !seen.has(e.id)) : null;
  if (firstNew)
    refocusFirst(document.querySelector<HTMLElement>(`[data-activity="${firstNew.id}"]`));
}
</script>

<template>
  <ApPanel index="S5" title="Activity" flush>
    <ApRemote
      :state="activity.state.value"
      loading-label="Loading activity…"
      @retry="activity.refetch"
    >
      <template #default="{ value }">
        <ApEmptyState v-if="value.items.length === 0" headline="No activity yet" />
        <ol v-else class="m-0 list-none p-0">
          <li
            v-for="e in value.items"
            :key="e.id"
            :data-activity="e.id"
            class="grid grid-cols-[120px_minmax(0,1fr)] gap-3 border-t border-hairline px-4 py-2.5 first:border-t-0"
          >
            <time :datetime="e.at" class="font-mono text-xs text-text-3">{{
              formatShort(new Date(e.at))
            }}</time>
            <span class="text-md text-readout"
              >{{ activityText(e)
              }}<span class="text-text-3"> · {{ e.actor?.name ?? "Not recorded" }}</span></span
            >
          </li>
        </ol>
        <PagedMore
          v-if="value.next !== null"
          class="border-t border-hairline px-4 py-2.5"
          :query="activity"
          :shown="value.items.length"
          :has-more="true"
          noun="events"
          label="Load older"
          :load="loadMore"
        />
      </template>
    </ApRemote>
  </ApPanel>
</template>

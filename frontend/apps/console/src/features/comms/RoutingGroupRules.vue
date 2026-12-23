<script setup lang="ts">
import { computed } from "vue";
import { usePagedQuery, type PageFetcher } from "@/api";
import { useMissionScope } from "@/shell";
import { ApLoadMore, ApPanel, ApRemote, ApTable, type ApColumn, craftLabel } from "@/ui";
import {
  directionLabel,
  fetchRoutingRules,
  type RoutingGroup,
  type RoutingRule,
  type RulesKey,
} from "./api.ts";

/** One routing group's rules, a page at a time: the server filters to the group's direction and role. */
const props = defineProps<{ group: RoutingGroup }>();
const scope = useMissionScope();

const fetchPage: PageFetcher<RulesKey, RoutingRule, { total: number }> = async (
  key,
  cursor,
  signal,
) => {
  const r = await fetchRoutingRules(key, cursor, signal);
  if (!r.ok) return r;
  return {
    ok: true,
    value: { items: r.value.rules, next: r.value.next_cursor, meta: { total: r.value.total } },
  };
};
const key = computed<RulesKey>(() => ({
  missionId: scope.value.mission.id,
  transportId: props.group.transport.id,
  direction: props.group.direction,
  role: props.group.role,
}));
const rules = usePagedQuery(key, fetchPage, (r) => r.id);
const columns: readonly ApColumn[] = [
  { key: "spacecraft", label: "Spacecraft" },
  { key: "rule", label: "Rule" },
];
</script>

<template>
  <ApPanel
    index="T2.1"
    :title="`${group.transport.name} · ${directionLabel(group.direction)} · ${group.role}`"
    flush
  >
    <template #meta
      ><RouterLink :to="{ name: 'setup.comms' }" class="text-text-3 hover:text-readout"
        >Close</RouterLink
      ></template
    >
    <ApRemote :state="rules.state.value" loading-label="Loading rules…" @retry="rules.refetch">
      <template #default="{ value }">
        <ApTable
          :columns="columns"
          :rows="value.items"
          :row-key="(r) => r.id"
          caption="Group rules"
          :virtual="{ rowHeight: 41, above: 100 }"
        >
          <template #cell-spacecraft="{ row }">
            <RouterLink
              :to="{ name: 'setup.spacecraft.one', params: { spacecraftId: row.spacecraft.id } }"
              class="text-readout no-underline hover:text-bright hover:underline max-md:hit-44"
              >{{ craftLabel(row.spacecraft) }}</RouterLink
            >
          </template>
          <template #cell-rule="{ row }"
            >{{ row.display_name
            }}<span v-if="!row.enabled" class="text-caution-text"> · disabled</span></template
          >
          <template #footer>
            <ApLoadMore
              class="border-t border-hairline px-4 py-2.5"
              :shown="value.items.length"
              :total="value.meta.total"
              noun="rules"
              :has-more="value.next !== null"
              :busy="rules.moreBusy.value"
              :error="rules.moreError.value !== null ? '' : null"
              end-reason="No more rules in this group"
              @more="rules.more"
            />
          </template>
        </ApTable>
      </template>
    </ApRemote>
  </ApPanel>
</template>

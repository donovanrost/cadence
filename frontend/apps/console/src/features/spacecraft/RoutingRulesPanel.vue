<script setup lang="ts">
import type { MissionId } from "@/api/index.ts";
import { computed, ref } from "vue";
import { decoders } from "@/api";
import {
  ApButton,
  ApEmptyState,
  ApMenuButton,
  ApMenuItem,
  ApPanel,
  ApTable,
  ApTag,
  formatCount,
  type ApColumn,
} from "@/ui";
import RemoveRouteSheet from "./RemoveRouteSheet.vue";
import { directionLabel, type RoutingRule } from "./detail.ts";
import { actionRows, routeTag, stationWord } from "./routes.ts";

/**
 * D4 Routing for this spacecraft. U79: each route says where it comes from, `Add extra route` sits
 * above the list, and the spacecraft's own routes have Edit and Remove…, both staged.
 */
const props = defineProps<{
  missionId: MissionId;
  spacecraftName: string;
  rules: readonly RoutingRule[];
  /** Stage into the change set (the spacecraft page's gate). */
  canStage: boolean;
}>();
const active = computed(() => props.rules.filter((r) => r.active));
const omitted = computed(() => decoders.omittedOf(props.rules));
const routeOf = computed(() => actionRows(active.value));
const remover = ref<InstanceType<typeof RemoveRouteSheet> | null>(null);
const columns = computed((): readonly ApColumn[] => [
  { key: "name", label: "Rule" },
  { key: "source", label: "Source" },
  { key: "direction", label: "Direction" },
  { key: "role", label: "Role" },
  { key: "transport", label: "Transport" },
  { key: "state", label: "State" },
  ...(props.canStage
    ? [{ key: "actions", label: "Actions", hiddenLabel: true, align: "end" as const }]
    : []),
]);
function remove(rule: RoutingRule) {
  const routeId = routeOf.value.get(rule.id);
  if (routeId)
    remover.value?.open({ routeId, name: rule.name, station: stationWord(rule.station) });
}
</script>

<template>
  <ApPanel index="D4" title="Routing" flush>
    <template #meta>
      {{ active.length }} active ·
      <RouterLink
        :to="{ name: 'setup.comms' }"
        class="text-readout no-underline hover:text-bright max-md:hit-44"
        >Comms &amp; routing →</RouterLink
      >
    </template>
    <div v-if="canStage" class="flex justify-end border-b border-hairline px-4 py-2.5">
      <ApButton size="compact" :to="{ query: { route: 'new' } }">Add extra route</ApButton>
    </div>

    <ApEmptyState
      v-if="active.length === 0"
      state="off"
      headline="No routing rule"
      sentence="It can't be contacted until a routing rule covers it."
    />
    <ApTable
      v-else
      :columns="columns"
      :rows="active"
      :row-key="(r) => r.id"
      caption="Routing rules"
    >
      <template #cell-name="{ row }">
        {{ row.name }}<span v-if="row.purpose" class="text-text-4"> · {{ row.purpose }}</span>
      </template>
      <template #cell-source="{ row }">
        <ApTag v-if="routeTag(row)" :label="routeTag(row)?.label" />
      </template>
      <template #cell-direction="{ row }">{{ directionLabel(row.direction) }}</template>
      <template #cell-role="{ row }"
        ><span class="capitalize">{{ row.role }}</span></template
      >
      <template #cell-transport="{ row }">{{ row.transport.name }}</template>
      <template #cell-state="{ row }">
        <span :class="row.enabled ? 'text-text-3' : 'text-caution-text'">{{
          row.enabled ? "Enabled" : "Disabled"
        }}</span>
      </template>
      <template #cell-actions="{ row }">
        <ApMenuButton v-if="routeOf.has(row.id)" :label="`Actions for ${row.name}`" align="end">
          <ApMenuItem :to="{ query: { route: routeOf.get(row.id) } }">Edit</ApMenuItem>
          <ApMenuItem @select="remove(row)">Remove…</ApMenuItem>
        </ApMenuButton>
      </template>
    </ApTable>
    <p
      v-if="omitted > 0"
      role="status"
      class="m-0 border-t border-hairline px-4 py-2 text-sm text-text-2"
    >
      Showing the first {{ formatCount(rules.length) }} of
      {{ formatCount(rules.length + omitted) }} routing rules. {{ formatCount(omitted) }} are not
      listed here.
    </p>
    <!-- #1201: what the routes need from the craft, e.g. the provider's name for it. -->
    <slot />
    <RemoveRouteSheet ref="remover" :mission-id="missionId" :spacecraft-name="spacecraftName" />
  </ApPanel>
</template>

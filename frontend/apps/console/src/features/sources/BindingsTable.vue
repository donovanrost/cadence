<script setup lang="ts" generic="B extends BindingRow">
import type { RouteLocationRaw } from "vue-router";
import type { BindingRow } from "./bindings.ts";
import { ApMenuButton, ApMenuItem, ApTable, ApTag, type ApColumn } from "@/ui";

/**
 * D2 and S2's rows: logical source (PLATFORM tag when platform-wide) · reads from · status · a row
 * menu (Switch…, History). Each screen says who may switch a row (`canSwitch`) and what "reads
 * from" shows (`reads`: a link to the source's page, or plain text).
 */
defineProps<{
  rows: readonly B[];
  canSwitch: (binding: B) => boolean;
  reads: (binding: B) => Readonly<{ label: string; to?: RouteLocationRaw }>;
}>();
defineEmits<{ switch: [binding: B]; history: [binding: B] }>();
const columns: readonly ApColumn[] = [
  { key: "logical", label: "Logical source", mono: true },
  { key: "reads", label: "Reads from" },
  { key: "status", label: "Status" },
  { key: "actions", label: "Actions", hiddenLabel: true, align: "end" },
];
const STATUS: Readonly<Record<BindingRow["status"], string>> = {
  active: "Active",
  disabled: "Disabled",
  superseded: "Superseded",
  unrecognized: "Unknown",
};
</script>

<template>
  <ApTable :columns="columns" :rows="rows" :row-key="(b) => b.id" caption="Bindings">
    <template #cell-logical="{ row }"
      ><span class="inline-flex items-center gap-2"
        >{{ row.logical_source
        }}<ApTag v-if="row.shared === true" state="neutral" label="PLATFORM" /></span
    ></template>
    <template #cell-reads="{ row }">
      <RouterLink v-if="reads(row).to" :to="reads(row).to!" class="text-readout hover:underline">{{
        reads(row).label
      }}</RouterLink>
      <template v-else>{{ reads(row).label }}</template>
    </template>
    <template #cell-status="{ row }"
      ><span class="text-text-2">{{ STATUS[row.status] }}</span></template
    >
    <template #cell-actions="{ row }"
      ><ApMenuButton data-binding-actions :label="`Actions for ${row.logical_source}`" align="end">
        <ApMenuItem v-if="canSwitch(row)" @select="$emit('switch', row)">Switch…</ApMenuItem>
        <ApMenuItem @select="$emit('history', row)">History</ApMenuItem>
      </ApMenuButton></template
    >
  </ApTable>
</template>

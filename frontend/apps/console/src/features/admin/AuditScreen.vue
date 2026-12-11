<script setup lang="ts">
import { actorName } from "@/api";
import {
  ApEmptyState,
  ApPageHeader,
  ApPanel,
  ApRemote,
  PagedMore,
  ApTable,
  formatShort,
  type ApColumn,
} from "@/ui";
import { AdminModeTag } from "@/shell";
import AuditAction from "./AuditAction.vue";
import AuditOrg from "./AuditOrg.vue";
import type { PlatformAuditEvent } from "./api.ts";
import { usePlatformAudit, type PlatformAuditRow } from "./usePlatformAudit.ts";

/**
 * Admin › Audit (api-ops): organizations created, cross-org invitations, service identities issued
 * or revoked, admin mode on and off. Events with an organization also show in that org's Audit.
 */
const audit = usePlatformAudit();
type Row = PlatformAuditRow;
/** lead 11-13: an event the console can't read keeps its place as "Unreadable entry". */
const readable = (r: Row): PlatformAuditEvent | null => ("unreadable" in r ? null : r);
const atText = (r: Row) => {
  const e = readable(r);
  return e ? formatShort(new Date(e.at)) : "—";
};
const whoText = (r: Row) => {
  const e = readable(r);
  return e ? actorName(e.actor) : "";
};
const columns: readonly ApColumn[] = [
  { key: "at", label: "Time", mono: true },
  { key: "actor", label: "Who" },
  { key: "action", label: "What" },
  { key: "org", label: "Organization" },
];
</script>

<template>
  <ApPageHeader label="Platform admin · audit" title="Audit" size="reading" />
  <ApPanel index="A1" title="Platform events" flush>
    <ApRemote :state="audit.state.value" loading-label="Loading audit…" @retry="audit.refetch">
      <template #default="{ value }">
        <ApEmptyState v-if="value.items.length === 0" headline="Nothing recorded yet" />
        <ApTable
          v-else
          :columns="columns"
          :rows="value.items"
          :row-key="(e) => e.id"
          caption="Platform audit"
        >
          <template #cell-at="{ row }">{{ atText(row) }}</template>
          <template #cell-actor="{ row }"
            >{{ whoText(row) }}<AdminModeTag v-if="readable(row)?.admin_mode === true" class="ml-2"
          /></template>
          <template #cell-action="{ row }"
            ><AuditAction :event="readable(row)" :raw="'raw' in row ? row.raw : []"
          /></template>
          <template #cell-org="{ row }"><AuditOrg :event="readable(row)" /></template>
        </ApTable>
        <PagedMore
          class="border-t border-hairline px-4 py-2.5"
          :query="audit"
          :shown="value.items.length"
          :has-more="value.next !== null"
          noun="events"
          label="Load older"
          end-reason="No older events"
        />
      </template>
    </ApRemote>
  </ApPanel>
</template>

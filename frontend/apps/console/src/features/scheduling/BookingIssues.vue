<script setup lang="ts">
import type { RouteLocationRaw } from "vue-router";
import { PROVIDER_NAME_ANCHOR } from "@/features/spacecraft/index.ts";
import { ApButton, ApListRow } from "@/ui";
import type { SpacecraftName } from "./names.ts";

/**
 * A · Demand's lead rows: rejected, failed, lost, not-sent and expired passes, each with ux's
 * reason sentence and its next step (ScheduleFlow K1 booking reasons, f05d68e9).
 */
type Row = Readonly<{
  snapshotId: string;
  spacecraftId: string | null;
  sentence: string;
  next: "replan" | "account" | "setup" | "spacecraft" | null;
  code: string | null;
}>;
const props = defineProps<{
  rows: readonly Row[];
  planId: string;
  nameOf: (id: string | null) => SpacecraftName | null;
}>();
defineEmits<{ focus: [spacecraftId: string] }>();
const NEXT = {
  replan: "Re-plan",
  account: "Check provider account",
  setup: "Fix in Setup",
  spacecraft: "Set provider name",
} as const satisfies Readonly<Record<NonNullable<Row["next"]>, string>>;
/** The next step's link; null when it needs the row's spacecraft and the row has none. */
function nextTo(row: Row): RouteLocationRaw | null {
  switch (row.next) {
    case null:
      return null;
    case "replan":
      return { name: "ops.contacts.replan", query: { plan: props.planId } };
    case "account":
      return { name: "org.provider-accounts" };
    case "setup":
      return { name: "setup.stations.providers" };
    // #1201: the craft's page, at "Provider name for this spacecraft" in its Routing.
    case "spacecraft":
      return row.spacecraftId
        ? {
            name: "setup.spacecraft.one",
            params: { spacecraftId: row.spacecraftId },
            hash: `#${PROVIDER_NAME_ANCHOR}`,
          }
        : null;
  }
}
</script>

<template>
  <ul v-if="rows.length > 0" class="m-0 list-none border-b border-hairline p-0">
    <ApListRow v-for="row in rows" :key="row.snapshotId" state="caution" :sentence="row.sentence">
      <template #title>
        <button
          type="button"
          class="max-md:hit-44 cursor-pointer border-0 bg-transparent p-0 text-left font-mono text-base font-semibold text-readout hover:underline"
          :title="row.code ?? undefined"
          @click="row.spacecraftId && $emit('focus', row.spacecraftId)"
        >
          {{ nameOf(row.spacecraftId)?.name ?? row.spacecraftId ?? "Unknown spacecraft" }}
        </button>
      </template>
      <template v-if="row.next && nextTo(row)" #action>
        <ApButton variant="ghost" size="compact" :to="nextTo(row) ?? undefined">{{
          NEXT[row.next]
        }}</ApButton>
      </template>
    </ApListRow>
  </ul>
</template>

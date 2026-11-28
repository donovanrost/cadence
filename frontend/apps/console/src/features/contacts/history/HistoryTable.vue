<script setup lang="ts">
import { computed } from "vue";
import { useRoute } from "vue-router";
import { ApStatusMark, ApTable, ApTag, type ApColumn } from "@/ui";
import { isHandStarted } from "../handStarted.ts";
import { neverLive, type HistoryRow } from "./history.ts";
import IdCell from "./IdCell.vue";
import { dayTime, stateView, stationName, windowText } from "./words.ts";

/**
 * U78 ledger. Wide: Window · Spacecraft · Station · State · Provider revision · Reservation ·
 * Scheduled contact; 768–1099 drops the two ids; a phone keeps a table: Start · Pass · State.
 * The Window (phone: Start) cell is the row link to `?contact=`; never whole-row click. A
 * hand-started contact carries a HAND-STARTED tag and no reservation, revision or schedule (—).
 */
const props = defineProps<{
  rows: readonly HistoryRow[];
  width: "phone" | "mid" | "wide";
  selectedId: string | null;
  caption: string;
  /** The spacecraft's name for a row (fleet row, else the row's own). */
  spacecraftName: (r: HistoryRow) => string;
}>();
const route = useRoute();
const columns = computed<readonly ApColumn[]>(() => {
  if (props.width === "phone") {
    return [
      { key: "start", label: "Start", mono: true },
      { key: "pass", label: "Pass" },
      { key: "state", label: "State" },
    ];
  }
  const ids: ApColumn[] =
    props.width === "wide"
      ? [
          { key: "reservation", label: "Reservation", mono: true },
          { key: "scheduled", label: "Scheduled contact", mono: true },
        ]
      : [];
  return [
    { key: "window", label: "Window", mono: true },
    { key: "spacecraft", label: "Spacecraft" },
    { key: "station", label: "Station" },
    { key: "state", label: "State" },
    { key: "revision", label: "Provider revision", mono: true, align: "end" },
    ...ids,
  ];
});
const to = (r: HistoryRow) => ({ query: { ...route.query, contact: r.id } });
const linkClass =
  "font-semibold whitespace-nowrap text-readout no-underline hover:text-bright hover:underline max-md:hit-44";
const booked = (r: HistoryRow) => (isHandStarted(r) ? null : r);
/** U78: a contact defined but never live shows when Cadence made its record, not a start. */
const createdLabel = (r: HistoryRow) =>
  `Created ${dayTime(Date.parse(r.starts_at))}, never started`;
</script>

<template>
  <ApTable :columns="columns" :rows="rows" :row-key="(r) => r.id" :caption="caption">
    <template #cell-window="{ row }">
      <span class="inline-flex flex-wrap items-center gap-2">
        <RouterLink
          :to="to(row)"
          :class="linkClass"
          :aria-current="row.id === selectedId ? 'true' : undefined"
          :aria-label="neverLive(row) ? createdLabel(row) : undefined"
          ><template v-if="neverLive(row)"
            ><span class="font-sans font-normal text-text-3">Created</span>
            {{ dayTime(Date.parse(row.starts_at)) }}</template
          ><template v-else>{{ windowText(row) }}</template></RouterLink
        >
        <ApTag v-if="isHandStarted(row)" label="HAND-STARTED" />
      </span>
    </template>
    <template #cell-start="{ row }">
      <span class="inline-flex flex-wrap items-center gap-2">
        <RouterLink
          :to="to(row)"
          :class="linkClass"
          :aria-current="row.id === selectedId ? 'true' : undefined"
          :aria-label="neverLive(row) ? createdLabel(row) : undefined"
          ><template v-if="neverLive(row)"
            ><span class="font-sans font-normal text-text-3">Created</span>
            {{ dayTime(Date.parse(row.starts_at)) }}</template
          ><template v-else>{{ dayTime(Date.parse(row.starts_at)) }}</template></RouterLink
        >
        <ApTag v-if="isHandStarted(row)" label="HAND-STARTED" />
      </span>
    </template>
    <template #cell-pass="{ row }">
      <span class="block">{{ spacecraftName(row) }}</span>
      <span class="block text-text-3"
        >{{ stationName(row.station) }}
        <span v-if="row.station.code" class="font-mono">{{ row.station.code }}</span></span
      >
    </template>
    <template #cell-spacecraft="{ row }">{{ spacecraftName(row) }}</template>
    <template #cell-station="{ row }"
      >{{ stationName(row.station) }}
      <span v-if="row.station.code" class="font-mono text-text-3">{{
        row.station.code
      }}</span></template
    >
    <template #cell-state="{ row }">
      <span class="inline-flex items-center gap-2 whitespace-nowrap"
        ><ApStatusMark :state="stateView(row).state" />{{ stateView(row).word }}</span
      >
    </template>
    <template #cell-revision="{ row }">{{ booked(row)?.provider_revision ?? "—" }}</template>
    <template #cell-reservation="{ row }">
      <IdCell :id="booked(row)?.id" label="reservation id" />
    </template>
    <template #cell-scheduled="{ row }">
      <IdCell :id="booked(row)?.scheduled_contact_id" label="scheduled contact id" />
    </template>
  </ApTable>
</template>

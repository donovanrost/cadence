<script setup lang="ts">
import type { MissionId, SpacecraftId, SpacecraftLocator } from "@/api/index.ts";
import { computed } from "vue";
import { useRemoteQuery } from "@/api/index.ts";
import {
  ApEmptyState,
  ApPanel,
  ApRemote,
  ApSegmented,
  ApTable,
  type ApColumn,
  formatClock,
  formatMonthDay,
} from "@/ui";
import { formatValue, withUnit } from "@/features/alarms/index.ts";
import type { TelemetryPoint } from "@/features/telemetry/index.ts";
import { fetchHistory } from "../api.ts";
import { rangeWindow, toSeries, type RangeKey } from "../model.ts";
import type { TimeAxis } from "../observations/api.ts";
import ObservationsView from "../observations/ObservationsView.vue";
import { toCsv } from "./model.ts";

/**
 * T3 Values for the focused point over T2's range and axis: per plot bucket (newest first, with
 * its CSV), or the raw observations behind them (#695), chosen in the URL (`?values=raw`).
 */
const props = defineProps<{
  missionId: MissionId;
  /** The craft by id or SCID reference (R94), its name when the row is known, its live id. */
  craft: SpacecraftLocator;
  label: string;
  focusId: SpacecraftId | null;
  point: TelemetryPoint;
  range: RangeKey;
  rangeLabel: string;
  axis: TimeAxis;
}>();
const mode = defineModel<"buckets" | "raw">("mode", { required: true });
const modes = [
  { value: "buckets" as const, label: "Per bucket" },
  { value: "raw" as const, label: "Raw observations" },
];
const win = (r: RangeKey) => {
  const w = rangeWindow(r, new Date());
  return { from: new Date(w.from), to: new Date(w.to) };
};
const values = useRemoteQuery(
  computed(() =>
    mode.value === "buckets" ? { p: props.point.id, r: props.range, a: props.axis } : null,
  ),
  (k, signal) => fetchHistory(props.missionId, k.p, props.craft, win(k.r), signal, k.a),
);
const valueRows = computed(() =>
  values.state.value.status === "ready"
    ? toSeries(values.state.value.value)
        .sort((a, b) => b.t - a.t)
        .map((r) => ({ ...r, key: String(r.t) }))
    : [],
);
const columns: readonly ApColumn[] = [
  { key: "t", label: "Time", mono: true },
  { key: "mean", label: "Value", mono: true, align: "end" },
  { key: "range", label: "Min – max", mono: true, align: "end" },
];
const csvHref = computed(() =>
  mode.value === "buckets" && valueRows.value.length
    ? `data:text/csv;charset=utf-8,${encodeURIComponent(toCsv(props.point.id, valueRows.value))}`
    : null,
);
</script>

<template>
  <ApPanel
    index="T3"
    :title="`Values · ${point.name}`"
    :meta="mode === 'buckets' ? 'newest first · per plot bucket' : 'newest first · raw'"
    pane
    flush
  >
    <template #meta>
      <span class="flex items-center gap-3">
        <ApSegmented v-model="mode" :options="modes" label="Values" variant="micro" />
        <a
          v-if="csvHref"
          :href="csvHref"
          :download="`${label}-${point.id}.csv`"
          class="max-md:hit-44 text-text-3 no-underline hover:text-readout"
          >Export CSV</a
        >
      </span>
    </template>
    <ObservationsView
      v-if="mode === 'raw'"
      :mission-id="missionId"
      :point-id="point.id"
      :spacecraft-id="craft"
      :focus-id="focusId"
      :window-key="range"
      :resolve-window="() => win(range)"
      :axis="axis"
      :live="true"
    />
    <ApRemote
      v-else
      :state="values.state.value"
      loading-label="LOADING VALUES…"
      @retry="values.refetch"
    >
      <ApEmptyState
        v-if="valueRows.length === 0"
        state="off"
        :headline="`No samples in the last ${rangeLabel}.`"
      />
      <ApTable v-else :columns="columns" :rows="valueRows" :row-key="(r) => r.key" caption="Values">
        <template #cell-t="{ row }">{{ formatMonthDay(row.t) }} {{ formatClock(row.t) }}Z</template>
        <template #cell-mean="{ row }">{{ withUnit(formatValue(row.mean), point.unit) }}</template>
        <template #cell-range="{ row }"
          >{{ formatValue(row.min) }} – {{ formatValue(row.max) }}</template
        >
      </ApTable>
    </ApRemote>
  </ApPanel>
</template>

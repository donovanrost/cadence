<script setup lang="ts">
import { computed, ref } from "vue";
import {
  describeApiError,
  usePagedQuery,
  type MissionId,
  type PointId,
  type SpacecraftId,
} from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import { throttle } from "@/features/fleet/index.ts";
import {
  ApButton,
  ApEmptyState,
  ApRemote,
  ApStatusMark,
  ApTable,
  ApTag,
  formatAbsolute,
  formatCount,
  type ApColumn,
} from "@/ui";
import { sampleLink } from "../sample/link.ts";
import { valueLine } from "../sample/words.ts";
import {
  fetchObservations,
  validities,
  type Observation,
  type ObservationsKey,
  type TimeAxis,
  type Validity,
} from "./api.ts";
import {
  effectiveView,
  receiptDelayWords,
  realmTag,
  revisionWords,
  VALIDITY_WORDS,
  valueWords,
} from "./words.ts";

/**
 * #695: a point's raw observations for one craft over the chart's window, newest first on the
 * chart's axis, a page at a time (Load more; "N shown", no total). The Observed cell links to the
 * Sample aside. A window ending now re-reads on `telemetry`, throttled; a failed re-read keeps rows.
 */
const props = defineProps<{
  missionId: MissionId;
  pointId: PointId;
  spacecraftId: SpacecraftId;
  /** A stable name for the window (its range or bounds); the read resolves it when it pages. */
  windowKey: string;
  resolveWindow: () => Readonly<{ from: Date; to: Date }>;
  axis: TimeAxis;
  /** The window ends now, so new observations arrive at the top. */
  live: boolean;
}>();
const chosen = ref<readonly Validity[]>(validities);
type ViewKey = Omit<ObservationsKey, "from" | "to"> & Readonly<{ windowKey: string }>;
const key = computed((): ViewKey | null =>
  chosen.value.length === 0
    ? null
    : {
        missionId: props.missionId,
        pointId: props.pointId,
        spacecraftId: props.spacecraftId,
        windowKey: props.windowKey,
        axis: props.axis,
        validity: chosen.value,
      },
);
const pages = usePagedQuery(
  key,
  (k: ViewKey, cursor, signal) => {
    const w = props.resolveWindow();
    return fetchObservations(
      { ...k, from: w.from.toISOString(), to: w.to.toISOString() },
      cursor,
      signal,
    );
  },
  (o) => o.sample_id,
  { scopeOf: (k) => `${k.missionId}|${k.pointId}|${k.spacecraftId}` },
);
const slow = throttle(() => {
  if (props.live) pages.refetch();
}, 15_000);
useMissionInvalidation(
  computed(() => props.missionId),
  ["telemetry"],
  slow.call,
);

function flip(v: Validity) {
  const has = chosen.value.includes(v);
  chosen.value = validities.filter((x) => (x === v ? !has : chosen.value.includes(x)));
}
const columns: readonly ApColumn[] = [
  { key: "observed", label: "Observed", mono: true },
  { key: "received", label: "Received", mono: true },
  { key: "value", label: "Value" },
  { key: "revision", label: "Revision", mono: true },
  { key: "effective", label: "In the charts" },
];
const linkClass =
  "font-semibold whitespace-nowrap text-readout no-underline hover:text-bright hover:underline max-md:hit-44";
const toSample = (o: Observation) =>
  o.spacecraft.scid === null
    ? null
    : sampleLink(o.spacecraft.scid, props.pointId, {
        id: o.sample_id,
        at: o.observed_at,
        receipt_time: o.receipt_time,
      });
const at = (iso: string) => formatAbsolute(new Date(iso));
</script>

<template>
  <div class="flex flex-col">
    <fieldset class="m-0 flex flex-wrap items-center gap-x-4 gap-y-1 border-0 px-4 py-2">
      <legend class="float-left mr-2 p-0 text-sm text-text-3">Recorded as</legend>
      <label
        v-for="v in validities"
        :key="v"
        class="flex min-h-8 cursor-pointer items-center gap-2 text-sm text-readout max-md:min-h-11"
      >
        <input
          type="checkbox"
          class="accent-[var(--color-readout)] [color-scheme:dark]"
          :checked="chosen.includes(v)"
          @change="flip(v)"
        />{{ VALIDITY_WORDS[v] }}
      </label>
    </fieldset>
    <p v-if="chosen.length === 0" role="status" class="m-0 px-4 py-3 text-md text-text-2">
      Choose at least one recorded state to see observations.
    </p>
    <ApRemote
      v-else
      :state="pages.state.value"
      loading-label="Reading the observations…"
      @retry="pages.refetch"
    >
      <template #default="{ value }">
        <p
          v-if="pages.refreshError.value"
          role="status"
          class="m-0 border-b border-hairline px-4 py-2 text-sm text-caution-text"
        >
          Couldn't refresh the observations: {{ describeApiError(pages.refreshError.value) }}.
          Showing what was read before.
        </p>
        <p v-if="pages.pending.value" role="status" class="m-0 px-4 py-2 text-sm text-text-3">
          Updating…
        </p>
        <ApEmptyState
          v-if="value.items.length === 0"
          state="off"
          :headline="
            chosen.length < validities.length
              ? 'No observations recorded that way in this window'
              : 'No observations in this window'
          "
        />
        <template v-else>
          <ApTable
            :columns="columns"
            :rows="value.items"
            :row-key="(o) => o.sample_id"
            caption="Raw observations, newest first"
          >
            <template #cell-observed="{ row }">
              <span class="inline-flex flex-wrap items-center gap-2">
                <RouterLink v-if="toSample(row)" :to="toSample(row) ?? ''" :class="linkClass">{{
                  at(row.observed_at)
                }}</RouterLink>
                <span v-else>{{ at(row.observed_at) }}</span>
                <ApTag v-if="realmTag(row)" :label="realmTag(row) ?? ''" />
              </span>
            </template>
            <template #cell-received="{ row }">
              <span class="block">{{ at(row.receipt_time) }}</span>
              <span v-if="row.generation_time === null" class="block font-sans text-sm text-text-3"
                >No generation time</span
              >
              <span
                v-else-if="receiptDelayWords(row)"
                class="block font-sans text-sm text-text-3"
                >{{ receiptDelayWords(row) }}</span
              >
            </template>
            <template #cell-value="{ row }">
              <span class="block">{{ valueWords(row, value.meta.unit) }}</span>
              <details class="text-sm text-text-3">
                <summary class="cursor-pointer">Technical details</summary>
                <dl class="m-0 mt-1 grid grid-cols-[auto_1fr] gap-x-3 font-mono text-xs break-all">
                  <dt>Raw</dt>
                  <dd class="m-0">{{ valueLine(row.raw_value) }}</dd>
                  <dt>Packet</dt>
                  <dd class="m-0">{{ row.packet_id ?? "Not recorded" }}</dd>
                  <dt>Evidence</dt>
                  <dd class="m-0">{{ row.evidence_id ?? "Not recorded" }}</dd>
                  <dt>Arrived on</dt>
                  <dd class="m-0">{{ row.source_endpoint?.label ?? "Not recorded" }}</dd>
                  <dt>Sample</dt>
                  <dd class="m-0">{{ row.sample_id }}</dd>
                </dl>
              </details>
            </template>
            <template #cell-revision="{ row }">{{ revisionWords(row) }}</template>
            <template #cell-effective="{ row }">
              <span class="inline-flex items-center gap-2"
                ><ApStatusMark :state="effectiveView(row).state" />{{
                  effectiveView(row).word
                }}</span
              >
              <span v-if="effectiveView(row).recorded" class="block text-sm text-text-3">{{
                effectiveView(row).recorded
              }}</span>
            </template>
          </ApTable>
          <div class="flex flex-wrap items-center gap-3 px-4 py-3">
            <span class="text-sm text-text-3">{{ formatCount(value.items.length) }} shown</span>
            <ApButton
              v-if="value.next"
              size="compact"
              :disabled="pages.moreBusy.value"
              disabled-reason="Loading…"
              @click="pages.more"
              >Load more</ApButton
            >
            <span v-if="pages.moreError.value" role="alert" class="text-sm text-caution-text"
              >Couldn't load more: {{ describeApiError(pages.moreError.value) }}</span
            >
          </div>
        </template>
      </template>
    </ApRemote>
  </div>
</template>

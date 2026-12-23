<script setup lang="ts">
import { tailPoints, useSpacecraftTail } from "./tail.ts";
import { computed, ref, watch } from "vue";
import { scidRef, type RemoteState, type Scid } from "@/api/index.ts";
import { useMissionScope } from "@/shell/index.ts";
import {
  formatAbsolute,
  formatClock,
  ApCallout,
  ApChip,
  ApPanel,
  ApRemote,
  ApSegmented,
  ApStatStrip,
  ApStatTile,
  isSameUtcDay,
  ApLoadMore,
} from "@/ui";
import {
  conditionWords,
  lastValueReadout,
  type Alarm,
  type AlarmsPage,
  type Episode,
  type EpisodeDetail,
} from "@/features/alarms/index.ts";
import type { FleetSpacecraft } from "@/features/fleet/index.ts";
import type { TelemetryPoint } from "@/features/telemetry/index.ts";
import AddPointSearch from "./AddPointSearch.vue";
import AlarmProvenance from "./AlarmProvenance.vue";
import PointPlot from "./telemetry/PointPlot.vue";
import TrendBlock from "./TrendBlock.vue";
import {
  formatRate,
  limitSegments,
  limitsCut,
  RANGES,
  ratePerHour,
  toSeries,
  trendSentence,
  type RangeKey,
} from "./model.ts";
import { usePointTrend } from "./useInvestigate.ts";
import type { AlarmSeed } from "./useAlarmContext.ts";

/**
 * B1 · Alarm trend: readouts (the episode's last value with its time, Rate), range, chart. Spec:
 * Investigate.md §B1. An alarm row carries no value or limits (#1117); the episode does.
 */
const props = defineProps<{
  scid: Scid;
  sc: FleetSpacecraft | null;
  alarms: RemoteState<AlarmsPage>;
  /** Load more of this spacecraft's alarms (#827): the list holds a page at a time. */
  more: { load: () => void; busy: boolean; failed: boolean };
  alarm: Alarm | null;
  /** U13: without ground limits, "no active alarm" is unknown, not nominal (qa #9). */
  limitsConfigured: boolean;
  /** Lifecycle episode for the shown alarm, when one exists: its last value, state and limits. */
  episode?: EpisodeDetail | null;
  /** No active alarm: the latest cleared episode, shown back in limits (§B1). */
  resolved?: Episode | null;
  /** The alarm context has not answered: the point's reads wait for it (QA-9401). */
  waiting?: boolean;
  /** What the context holds of the first history and intervals. */
  seed?: AlarmSeed;
}>();
defineEmits<{ retry: [] }>();
const range = defineModel<RangeKey>("range", { required: true });
const scope = useMissionScope();
/** The reads go by SCID and do not wait for the row (R94). */
const craft = computed(() => scidRef(props.scid));
const label = computed(() => props.sc?.name ?? `SCID ${String(props.scid)}`);
/** What B1 plots: the alarm's point, else the last resolved alarm's. */
/** Set while the list holds only part of this spacecraft's active alarms (#827). */
const partial = computed(() => {
  const s = props.alarms;
  return s.status === "ready" && s.value.next !== null
    ? { shown: s.value.alarms.length, total: s.value.total }
    : null;
});

const subject = computed(() => {
  const a = props.alarm;
  if (a) {
    const thresholds = props.episode?.thresholds ?? null;
    return { id: a.point.id, name: a.point.name, unit: a.point.unit, thresholds };
  }
  const r = props.resolved;
  return r
    ? { id: r.point.id, name: r.point.name, unit: r.point.unit, thresholds: r.thresholds }
    : null;
});
/** "Resolved at 02:31:07Z" today, else with the date (§4). */
const resolvedAt = computed(() => {
  const at = props.resolved?.cleared_at;
  if (!at) return null;
  const d = new Date(at);
  return isSameUtcDay(at, new Date()) ? `${formatClock(d)}Z` : formatAbsolute(d);
});

const trend = usePointTrend(
  computed(() => scope.value.mission.id),
  craft,
  computed(() => (props.waiting ? null : (subject.value?.id ?? null))),
  range,
  computed(() => props.sc?.id ?? null),
  props.seed,
);
const rangeLabel = computed(
  () => RANGES.find((r) => r.value === range.value)?.label ?? range.value,
);
/**
 * Added points (§B1: max 3, chips with remove): stacked under the alarm's plot on the same time
 * axis and crosshair, each with its own unit and limits (never two y-axes on one plot).
 */
const MAX_ADDED = 3;
const added = ref<TelemetryPoint[]>([]);
watch(
  () => props.scid,
  () => (added.value = []),
);
const plotted = computed(() => [
  ...(subject.value ? [subject.value.id] : []),
  ...added.value.map((p) => p.id),
]);
const addPoint = (p: TelemetryPoint) => {
  if (added.value.length < MAX_ADDED) added.value = [...added.value, p];
};
const removePoint = (id: string) => (added.value = added.value.filter((p) => p.id !== id));
const hover = ref<number | null>(null);
/** M8 live tail for the shown points; history stays authoritative and refetches as before. */
const tail = useSpacecraftTail(
  computed(() => scope.value.mission.id),
  computed(() => props.sc?.id ?? null),
  plotted,
  () => trend.history.refetch(),
);
const view = computed(() => {
  const h = trend.history.state.value;
  const a = subject.value;
  if (h.status !== "ready" || !a) return null;
  const historySeries = toSeries(h.value);
  const lastBucket = historySeries.at(-1)?.t ?? Date.parse(h.value.from);
  const live = tailPoints(tail.tails.value.get(a.id) ?? [], lastBucket);
  const series = [...historySeries, ...live];
  const window = {
    from: Date.parse(h.value.from),
    to: Math.max(Date.parse(h.value.to), live.at(-1)?.t ?? 0),
  };
  const i = trend.intervals.state.value;
  const limits = limitSegments(i.status === "ready" ? i.value : null, window, a.thresholds);
  return {
    window,
    series,
    limits,
    rate: ratePerHour(series, h.value.bucket_width_ms),
    stepMs: h.value.bucket_width_ms,
    sentence: trendSentence(
      a.name,
      rangeLabel.value,
      series,
      limits,
      limitsCut(i.status === "ready" ? i.value : null),
    ),
  };
});

const tone = computed(() =>
  props.alarm?.severity === "critical"
    ? "crit"
    : props.alarm?.severity === "caution"
      ? "caution"
      : undefined,
);
/** Words only (ids are never case-transformed; the literal id goes in the meta, untransformed). */
const title = computed(() =>
  props.alarm
    ? `${props.alarm.point.subsystem ?? "Point"} · ${conditionWords(props.episode?.source_state ?? null) ?? "out of limits"}`
    : props.resolved
      ? "Last alarm · back in limits"
      : "Alarm trend",
);
/** #1117: never a live reading; absent (no tile) without the episode's value. */
const last = computed(() => lastValueReadout(props.episode));
const ranges = RANGES.map((r) => ({ value: r.value, label: r.label }));
</script>

<template>
  <ApPanel index="B1" :title="title" v-bind="tone ? { alert: tone } : {}" class="flex-none">
    <template v-if="!alarm && resolved" #meta>
      <span class="font-mono normal-case">{{ resolved.point.name }}</span>
    </template>
    <template v-else-if="alarm" #meta>
      <span class="font-mono normal-case">{{ alarm.point.name }}</span
      ><template v-if="alarm.first_crossed_at">
        · first crossed {{ formatAbsolute(new Date(alarm.first_crossed_at)) }}</template
      >
    </template>
    <ApRemote :state="alarms" loading-label="LOADING ALARMS…" @retry="$emit('retry')">
      <ApLoadMore
        v-if="partial"
        class="mb-3"
        :shown="partial.shown"
        :total="partial.total"
        :noun="`active alarms on ${label}`"
        :has-more="true"
        :busy="more.busy"
        :error="more.failed ? '' : null"
        @more="more.load"
      />
      <ApCallout v-if="!alarm && !limitsConfigured" tone="off">
        Ground limits aren't configured, so no point on {{ label }} is checked against limits.
      </ApCallout>
      <ApCallout v-else-if="!subject" tone="nominal">No active alarm on {{ label }}.</ApCallout>
      <div v-else class="flex flex-col gap-3">
        <slot name="lifecycle" />
        <AlarmProvenance v-if="episode" :episode="episode" :scid="scid" />
        <div class="flex flex-wrap items-end justify-between gap-3">
          <ApCallout v-if="!alarm" tone="nominal" class="flex-1">
            Resolved at {{ resolvedAt ?? "an unknown time" }} · back in limits.
          </ApCallout>
          <ApStatStrip v-else :columns="last ? 2 : 1" label="Readouts" class="min-w-[240px] flex-1">
            <ApStatTile
              v-if="last"
              :label="last.label"
              :value="last.value"
              :caption="last.caption"
              :unit="alarm.point.unit ?? undefined"
              :state="tone ?? 'neutral'"
            />
            <ApStatTile
              label="Rate"
              :value="view?.rate == null ? null : formatRate(view.rate)"
              :caption="
                view?.rate == null
                  ? 'needs 15 min of data'
                  : alarm.point.unit
                    ? `${alarm.point.unit}/h`
                    : 'per hour'
              "
            />
          </ApStatStrip>
          <ApSegmented v-model="range" :options="ranges" label="Chart window" variant="micro" />
        </div>
        <TrendBlock
          :point-name="subject.name"
          :unit="subject.unit"
          :range-label="rangeLabel"
          :history="trend.history.state.value"
          :view="view"
          :height="episode ? 170 : 220"
          v-model:hover="hover"
          @retry="trend.history.refetch"
        />
        <div class="flex flex-wrap items-center gap-2">
          <ApChip
            v-for="p in added"
            :key="p.id"
            removable
            :remove-label="`Remove ${p.name}`"
            @remove="removePoint(p.id)"
            >{{ p.name }}</ApChip
          >
          <AddPointSearch
            :mission-id="scope.mission.id"
            :spacecraft-id="craft"
            :exclude="plotted"
            :full="added.length >= MAX_ADDED"
            @add="addPoint"
          />
        </div>
        <PointPlot
          v-for="p in added"
          :key="p.id"
          v-model:hover="hover"
          :mission-id="scope.mission.id"
          :spacecraft-id="craft"
          :focus-id="sc?.id ?? null"
          :point="p"
          :range="range"
          :range-label="rangeLabel"
          :tail="tail.tails.value.get(p.id) ?? []"
          :height="110"
          :bands="[]"
        />
      </div>
    </ApRemote>
  </ApPanel>
</template>

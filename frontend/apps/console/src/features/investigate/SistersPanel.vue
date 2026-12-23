<script setup lang="ts">
import { computed, type Ref } from "vue";
import { RouterLink } from "vue-router";
import { useMissionScope } from "@/shell/index.ts";
import {
  useNow,
  ApCallout,
  ApEmptyState,
  ApListRow,
  ApPanel,
  ApRemote,
  planeWord,
  PagedMore,
} from "@/ui";
import { type Alarm } from "@/features/alarms/index.ts";
import { fleetOpState, usePlanePeersOf, type FleetSpacecraft } from "@/features/fleet/index.ts";
import { scidRef, type RemoteState, type Scid } from "@/api/index.ts";
import { sisters } from "./model.ts";
import PlaneRing from "./PlaneRing.vue";
import SisterSpark from "./SisterSpark.vue";
import { aosShort } from "./sisters.ts";
import { useSisterAlarms, useSistersOfAlarms } from "./useInvestigate.ts";
import type { Take } from "./useAlarmContext.ts";
import type { Histories } from "./api.ts";
import { useSisterSparks } from "./useSisterSparks.ts";

/**
 * B4 · Same plane, same point currently in limits: the plane ring, then each sister with its value,
 * next AOS and a 6 h sparkline (the first 12, all in one batched read). Titled "same point in limits" because the
 * backend doesn't compute signature similarity (ux decision). Hidden content without a plane.
 */
defineEmits<{ "retry-row": [] }>();
const props = defineProps<{
  scid: Scid;
  /** The row, when it has landed: the panel's reads go by SCID and do not wait for it (QA-9401). */
  sc: FleetSpacecraft | null;
  /** The row's own read, so a row that failed is said, not a loading that never ends. */
  row: RemoteState<unknown>;
  alarm: Alarm | null;
  /** The link's `?alarm=` and `?point=`: which alarm "the sisters" are of, as the context reads it. */
  hints: Readonly<{ alarm: string | null; point: string | null }>;
  /** The alarm context's sparklines, handed over once; `waiting` holds them until it answered. */
  seed?: Take<Histories>;
  waiting?: boolean;
}>();
const scope = useMissionScope();
const now = useNow();
const SPARKS = 12;
const craft = computed(() => scidRef(props.scid));
const missionId = computed(() => scope.value.mission.id);
// The server finds the plane and the alarm's point from the craft itself, so this read goes out at
// setup, beside the row and the alarms read, and the panel is one request deep. It names the point
// it took (`scoped_point_id`): when the alarm shown is on another point (a deep link past the first
// page, a change since), the panel reads, as it always did, by the alarm's own point and plane.
const bySister = useSistersOfAlarms(
  missionId,
  computed(() => ({ craft: craft.value, alarm: props.hints.alarm, point: props.hints.point })),
);
const other = computed(() => {
  const s = bySister.state.value;
  return (
    s.status === "ready" &&
    props.alarm !== null &&
    s.value.scoped_point_id !== undefined &&
    s.value.scoped_point_id !== props.alarm.point.id
  );
});
const byPoint = useSisterAlarms(
  missionId,
  computed(() =>
    other.value && props.alarm && props.sc?.plane != null
      ? { pointId: props.alarm.point.id, plane: props.sc.plane, spacecraftId: props.sc.id }
      : null,
  ),
);
const pointAlarms = computed(() => (other.value ? byPoint : bySister));
/** The plane's spacecraft for the ring: one plane page of the fleet read, never the whole fleet. */
const fleet = usePlanePeersOf(missionId, craft as Readonly<Ref<string | null>>).peers;
const planeLabel = computed(() => planeWord(props.sc?.plane ?? null) ?? "Plane");
const planeSize = computed(
  () => fleet.value.filter((o) => o.plane === (props.sc?.plane ?? null)).length - 1,
);
const rows = computed(() => {
  const s = pointAlarms.value.state.value;
  return s.status === "ready" && props.alarm && props.sc
    ? sisters(s.value.alarms, fleet.value, props.sc, props.alarm.point.id)
    : [];
});
const sparks = useSisterSparks(
  computed(() => scope.value.mission.id),
  computed(() => (props.waiting ? null : (props.alarm?.point.id ?? null))),
  computed(() => rows.value.slice(0, SPARKS).map((r) => r.sc.id)),
  props.seed,
);
/** How many sisters are in alarm on this point, from the server (all pages, not those loaded). */
const inAlarm = computed(() => {
  const s = pointAlarms.value.state.value;
  return s.status === "ready" ? s.value.total : rows.value.length;
});
/** Set while only part of them is loaded (#827). */
const partial = computed(() => {
  const s = pointAlarms.value.state.value;
  return s.status === "ready" && s.value.next !== null
    ? { shown: s.value.alarms.length, total: s.value.total }
    : null;
});
const tones = computed(
  () =>
    new Map(
      rows.value.map(
        (r) => [r.sc.id, r.alarm.severity === "critical" ? "crit" : "caution"] as const,
      ),
    ),
);
</script>

<template>
  <ApPanel
    index="B4"
    :title="`${planeLabel} · same point in limits`"
    v-bind="alarm && sc && sc.plane !== null ? { meta: `${inAlarm} of ${planeSize}` } : {}"
    pane
    flush
  >
    <ApRemote
      v-if="sc === null"
      :state="row"
      loading-label="LOADING…"
      @retry="$emit('retry-row')"
    />
    <ApEmptyState
      v-else-if="sc.plane === null"
      state="off"
      headline="No plane on record"
      sentence="This spacecraft has no plane, so there are no plane sisters to compare."
    />
    <ApEmptyState
      v-else-if="!alarm"
      headline="Nothing to compare"
      sentence="Sisters are shown for the point in alarm on this spacecraft."
    />
    <ApRemote
      v-else
      :state="pointAlarms.state.value"
      loading-label="LOADING…"
      @retry="pointAlarms.refetch"
    >
      <PagedMore
        v-if="partial"
        class="border-b border-hairline-faint px-4 py-2"
        :query="pointAlarms"
        :shown="partial.shown"
        :total="partial.total"
        :has-more="true"
        :noun="`${planeLabel.toLowerCase()} sisters in alarm`"
      />
      <div class="flex justify-center border-b border-hairline-faint py-2">
        <PlaneRing :fleet="fleet" :sc="sc" :sisters="tones" />
      </div>
      <ApCallout v-if="rows.length === 0" tone="nominal">
        No other spacecraft in {{ planeLabel.toLowerCase() }} have {{ alarm.point.name }} out of
        limits.
      </ApCallout>
      <ul v-else class="m-0 list-none p-0">
        <ApListRow
          v-for="(row, i) in rows"
          :key="row.alarm.id"
          :state="fleetOpState(row.alarm.severity === 'critical' ? 'critical' : 'caution')"
        >
          <template #sentence>
            <!-- #1117: an alarm row carries no value, so a sister shows its point and next AOS. -->
            <span class="font-mono text-text-3 normal-case">{{ alarm.point.name }}</span
            ><template v-if="aosShort(row.sc, now)"> · {{ aosShort(row.sc, now) }}</template>
          </template>
          <template v-if="i < SPARKS" #action>
            <SisterSpark
              :points="sparks.points.value.get(row.sc.id) ?? null"
              :tone="tones.get(row.sc.id) ?? 'caution'"
            />
          </template>
          <template #title>
            <RouterLink
              :to="{
                name: 'ops.spacecraft',
                params: { scId: row.sc.scid, tab: 'investigate' },
                query: { alarm: row.alarm.id },
              }"
              class="max-md:hit-44 text-readout no-underline hover:text-bright hover:underline"
              >{{ row.sc.name }}</RouterLink
            >
          </template>
        </ApListRow>
      </ul>
    </ApRemote>
  </ApPanel>
</template>

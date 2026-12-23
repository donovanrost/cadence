<script setup lang="ts">
import { computed, ref, watch } from "vue";
import { useRoute } from "vue-router";
import { pointIdParam, scidRef, type RemoteState, type Scid } from "@/api/index.ts";
import { ApKeyValue } from "@/ui";
import { episodeFor, type AlarmsPage } from "@/features/alarms/index.ts";
import { useMissionScope } from "@/shell/index.ts";
import type { FleetSpacecraft } from "@/features/fleet/index.ts";
import AlarmTrendPanel from "./AlarmTrendPanel.vue";
import EventLogPanel from "./EventLogPanel.vue";
import EpisodeBar from "./EpisodeBar.vue";
import SistersPanel from "./SistersPanel.vue";
import { SpacecraftProtocolPanel } from "@/features/protocol/index.ts";
import { logLines } from "./eventLog.ts";
import { sampleLink } from "./sample/link.ts";
import {
  useEpisodeDetail,
  useResolvedEpisode,
  useSpacecraftEpisodes,
  useSpacecraftEvents,
} from "./useInvestigate.ts";
import { useAlarmContext } from "./useAlarmContext.ts";
import { useEpisodeEvents } from "./useEpisodeEvents.ts";
import { DEFAULT_RANGE, pickAlarm, wantsMorePages, type RangeKey } from "./model.ts";

/** J2 · Investigate tab: B1 trend, B2 events, B4 same point in limits, technical details. */
const props = defineProps<{
  scid: Scid;
  /** The row; null until its read lands (the reads here go by SCID and do not wait for it). */
  sc: FleetSpacecraft | null;
  /** The row's own read (the sisters panel says a failed one). */
  row: RemoteState<unknown>;
  alarms: RemoteState<AlarmsPage>;
  /** Load more of this spacecraft's alarms (#827). */
  more: { load: () => void; busy: boolean; failed: boolean };
  limitsConfigured: boolean;
}>();
defineEmits<{ retry: []; retryRow: [] }>();
const route = useRoute();
const craft = computed(() => scidRef(props.scid));
const range = ref<RangeKey>(DEFAULT_RANGE);

const alarm = computed(() => {
  const state = props.alarms;
  const id = typeof route.query.alarm === "string" ? route.query.alarm : null;
  const point = typeof route.query.point === "string" ? pointIdParam(route.query.point) : null;
  return state.status === "ready" ? pickAlarm(state.value.alarms, id, point) : null;
});

// An alarm asked for (?alarm=, ?point=) that is on a page not loaded yet: load pages until it
// arrives, there are none left, or MAX_AUTO_PAGES (5) have been loaded for it, so a deep link lands on
// the right alarm and an id that doesn't exist can't page through the whole list (#827). Past the
// bound the "Showing N of M" line and Load more are what the person has.
const autoPages = ref(0);
// Reset by value: the key is the link itself, so any other query change leaves the count alone.
watch(
  () => `${String(route.query.alarm ?? "")}|${String(route.query.point ?? "")}`,
  () => {
    autoPages.value = 0;
  },
);
watch(
  () => {
    const s = props.alarms;
    if (s.status !== "ready" || props.more.busy || props.more.failed) return false;
    return wantsMorePages(
      s.value.alarms,
      s.value.next,
      {
        alarm: typeof route.query.alarm === "string" ? route.query.alarm : null,
        point: typeof route.query.point === "string" ? route.query.point : null,
      },
      autoPages.value,
    );
  },
  (missing) => {
    if (!missing) return;
    autoPages.value += 1;
    props.more.load();
  },
  { immediate: true },
);

const scope = useMissionScope();
const missionId = computed(() => scope.value.mission.id);
const episodes = useSpacecraftEpisodes(missionId, craft);
/**
 * QA-9401: the point the screen is about (the alarm's, else the newest cleared episode's) is learned
 * on the server, and its history, intervals and episode come back with it: one read at setup, beside
 * the ones that need no point. The reads below that wait for the point stay paused until it answers;
 * they take what it holds once and are plain reads after (a refetch, a retry, another range).
 */
const hints = computed(() => ({
  alarm: typeof route.query.alarm === "string" ? route.query.alarm : null,
  point: typeof route.query.point === "string" ? route.query.point : null,
}));
const context = useAlarmContext(missionId, craft, hints, { sisters: "panel" });
/**
 * The lifecycle episode behind the shown alarm (same spacecraft and point). The episodes list is the
 * truth once it has answered, so a clear and a re-raise on the same point shows the new episode; the
 * context's open episode only stands in for the first paint, while the list is still being read.
 */
const episodeId = computed(() => {
  if (!context.settled.value || !alarm.value) return null;
  const s = episodes.state.value;
  if (s.status === "ready")
    return episodeFor(s.value.episodes, null, alarm.value.point.id)?.id ?? null;
  if (s.status !== "loading") return null;
  const held = context.value.value?.episode;
  return held && held.status !== "cleared" && held.point.id === alarm.value.point.id
    ? held.id
    : null;
});
const detail = useEpisodeDetail(missionId, episodeId, context.seed.episode);
const episode = computed(() =>
  episodeId.value && detail.state.value.status === "ready" ? detail.state.value.value : null,
);
/**
 * §B1: with no active alarm, the latest cleared one shows "back in limits". Its first value is the
 * context's; a change of alarms refetches it in place (never back to loading).
 */
const resolvedRead = useResolvedEpisode(missionId, craft, context.settled, context.seed.resolved);
const resolved = computed(() =>
  alarm.value === null && resolvedRead.state.value.status === "ready"
    ? resolvedRead.state.value.value
    : null,
);
// The first paint is done once the alarms, the context and the cleared read have answered: what no read took by then
// is dropped, never handed over to a later read.
watch(
  () =>
    context.settled.value &&
    props.alarms.status !== "loading" &&
    resolvedRead.state.value.status !== "loading",
  (done) => {
    if (done) context.settleFirstPaint();
  },
  { immediate: true, flush: "post" },
);
const permissions = computed(() =>
  episodes.state.value.status === "ready" ? episodes.state.value.value.permissions : [],
);
const episodeEvents = useEpisodeEvents(missionId, episode);
const episodeNote = computed(() =>
  episode.value
    ? {
        loaded: episodeEvents.shown.value.length,
        total: episodeEvents.total.value,
        canLoadOlder: episodeEvents.canLoadOlder.value,
        busy: episodeEvents.busy.value,
        failed: episodeEvents.failed.value,
      }
    : undefined,
);
const events = useSpacecraftEvents(missionId, craft);
const lines = computed(() =>
  logLines(
    events.state.value.status === "ready" ? events.state.value.value.events : null,
    episode.value
      ? {
          pointId: episode.value.point.id,
          openedAt: episode.value.opened_at,
          clearedAt: episode.value.cleared_at,
          events: episodeEvents.shown.value,
        }
      : null,
    // ux U71 A7 / U80: 'Show sample' opens Telemetry on the alarm's point, centred and ringed,
    // with the Sample aside open on it.
    (s) => (episode.value ? sampleLink(props.scid, episode.value.point.id, s) : null),
  ),
);
function refreshEpisode() {
  episodes.refetch();
  detail.refetch();
}

const details = computed(() => [
  ...(props.sc ? [{ key: "sc", label: "Spacecraft id", value: props.sc.id, mono: true }] : []),
  ...(props.sc?.profile
    ? [{ key: "profile", label: "Profile id", value: props.sc.profile.id, mono: true }]
    : []),
  ...(alarm.value
    ? [
        { key: "point", label: "Point id", value: alarm.value.point.id, mono: true },
        { key: "alarm", label: "Alarm id", value: alarm.value.id, mono: true },
      ]
    : []),
]);
</script>

<template>
  <div
    class="grid grid-cols-1 gap-2.5 console:min-h-0 console:flex-1 console:grid-cols-[minmax(0,1fr)_380px]"
  >
    <div class="flex flex-col gap-2.5 console:min-h-0">
      <AlarmTrendPanel
        v-model:range="range"
        :scid="scid"
        :sc="sc"
        :alarms="alarms"
        :more="more"
        :limits-configured="limitsConfigured"
        :alarm="alarm"
        :episode="episode"
        :resolved="resolved"
        :waiting="!context.settled.value"
        :seed="context.seed"
        @retry="$emit('retry')"
      >
        <template v-if="episode" #lifecycle>
          <EpisodeBar :episode="episode" :permissions="permissions" @changed="refreshEpisode" />
        </template>
      </AlarmTrendPanel>
      <EventLogPanel
        class="min-h-[120px] flex-1"
        :state="events.state.value"
        :lines="lines"
        :scid="scid"
        :episode-events="episodeNote"
        @retry="events.refetch"
        @older="episodeEvents.older"
      />
    </div>
    <aside class="flex flex-col gap-2.5 console:min-h-0" aria-label="Context">
      <SistersPanel
        class="min-h-[120px] flex-1"
        :scid="scid"
        :sc="sc"
        :row="row"
        :alarm="alarm"
        :hints="hints"
        :seed="context.seed.sparks"
        :waiting="!context.settled.value"
        @retry-row="$emit('retryRow')"
      />
      <!-- #1211: this craft's open relay refusal and newest protocol anomalies; keyed on the
           mission, whose shared read it holds (the shell reuses this screen across missions). -->
      <SpacecraftProtocolPanel
        :key="missionId"
        class="flex-none"
        :mission-id="missionId"
        :scid="scid"
        :spacecraft-id="sc?.id ?? null"
      />
      <details class="flex-none border border-hairline bg-panel px-4 py-2.5">
        <summary class="ap-label cursor-pointer">Technical details</summary>
        <div class="pt-2.5"><ApKeyValue :items="details" /></div>
      </details>
    </aside>
  </div>
</template>

<script setup lang="ts">
import { scidParam, scidRef } from "@/api/index.ts";
import { computed, watch } from "vue";
import { useRoute } from "vue-router";
import { useMissionScope, useMobileHeader } from "@/shell";
import {
  ApCallout,
  ApEmptyState,
  ApPanel,
  ApRemote,
  formatCountdown,
  formatRelative,
  useNow,
  planeCode,
} from "@/ui";
import { conditionWords, episodeFor } from "@/features/alarms/index.ts";
import { useFleetSpacecraft } from "@/features/fleet/index.ts";
import {
  DEFAULT_RANGE,
  limitSegments,
  limitsCut,
  pickAlarm,
  RANGES,
  ratePerHour,
  toSeries,
  trendSentence,
  EpisodeBar,
  useEpisodeDetail,
  useAlarmContext,
  usePointTrend,
  useSpacecraftAlarms,
  useSpacecraftEpisodes,
  useSisterCount,
} from "@/features/investigate/index.ts";
import MobileAlarmPanel from "./MobileAlarmPanel.vue";
import { usePeopleNames, useYourGo } from "@/features/commands/index.ts";
import YourGoBlock from "./YourGoBlock.vue";

/**
 * J6 paged view (Mobile.md), the ops.spacecraft route under 768px: is this real? Alarm, its trend
 * and timing first, then "Your GO is requested" when a request awaiting your GO targets it, then
 * Acknowledge / Hand off (fe-ops' EpisodeBar, stacked).
 */
const route = useRoute("ops.spacecraft");
const scope = useMissionScope();
const now = useNow();
const missionId = computed(() => scope.value.mission.id);
const scid = computed(() => scidParam(route.params.scId));
/**
 * "Your GO" and the people names are asked at setup, by the route's SCID, beside the row read: the
 * block that shows them mounts later, but their reads do not wait for it (QA-MS302).
 */
const nameOf = usePeopleNames();
const yourGo = useYourGo(missionId, scid);
/** The spacecraft's row by SCID (`GET /fleet/spacecraft/scid:<n>`), beside its alarms by SCID. */
const fleet = useFleetSpacecraft(missionId, scid);
const sc = computed(() => {
  const f = fleet.state.value;
  return f.status === "ready" ? f.value.spacecraft : null;
});
/** The SCID is in no spacecraft of this mission: a state of its own, not a failed read. */
const notFound = computed(() => {
  const f = fleet.state.value;
  return f.status === "failed" && f.error.kind === "not_found";
});
const alarms = useSpacecraftAlarms(
  missionId,
  computed(() => (scid.value === null ? null : `scid:${scid.value}`)),
);
const alarm = computed(() => {
  const a = alarms.state.value;
  const id = typeof route.query.alarm === "string" ? route.query.alarm : null;
  return a.status === "ready" ? pickAlarm(a.value.alarms, id) : null;
});

/** The lifecycle episode behind the shown alarm (Acknowledge / Hand off; Mobile.md §4). */
const episodes = useSpacecraftEpisodes(
  missionId,
  computed(() => (scid.value === null ? null : `scid:${scid.value}`)),
);
/**
 * QA-9401: the point, its trend, its episode and the sister count come from one context read at
 * setup, beside the others; the reads that wait for the point stay paused until it answers, take
 * what it holds once and are plain reads after.
 */
const context = useAlarmContext(
  missionId,
  computed(() => (scid.value === null ? null : scidRef(scid.value))),
  computed(() => ({
    alarm: typeof route.query.alarm === "string" ? route.query.alarm : null,
    point: null,
  })),
  { sisters: "count" },
);
// The episodes list is the truth once it has answered (a clear and a re-raise on the same point is
// the new episode); the context's open episode only stands in for the first paint.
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
const permissions = computed(() =>
  episodes.state.value.status === "ready" ? episodes.state.value.value.permissions : [],
);
function refreshEpisode() {
  episodes.refetch();
  detail.refetch();
}

/**
 * Mobile.md §1's "3 sisters in P07 …": same plane, same point out of limits now (B4's v1 rule).
 * It says "out of limits", not "trending": nothing here computes a trend across sisters. The
 * server counts them (`total`, one row asked for): the phone never loads the fleet's alarms.
 */
// Live: refetched on a change of alarms or limits. The context's count is only its first value.
const sisterCount = useSisterCount(
  missionId,
  computed(() => (scid.value === null ? null : `scid:${scid.value}`)),
  computed(() => (context.settled.value ? (alarm.value?.point.id ?? null) : null)),
  context.seed.sisterCount,
);
const sisterLine = computed(() => {
  const s = sisterCount.state.value;
  if (s.status !== "ready") return null;
  const plane = sc.value?.plane ?? context.value.value?.sisters?.plane ?? null;
  return sisterWords(s.value, plane);
});
function sisterWords(n: number, plane: number | null): string | null {
  if (plane === null || n === 0) return null;
  return `${n} ${n === 1 ? "sister" : "sisters"} in ${planeCode(plane)} out of limits`;
}
watch(
  () => context.settled.value && alarms.state.value.status !== "loading",
  (done) => {
    if (done) context.settleFirstPaint();
  },
  { immediate: true, flush: "post" },
);
const range = computed(() => DEFAULT_RANGE);
const rangeLabel = RANGES.find((r) => r.value === DEFAULT_RANGE)?.label ?? DEFAULT_RANGE;
const trend = usePointTrend(
  missionId,
  computed(() => (scid.value === null ? null : scidRef(scid.value))),
  computed(() => (context.settled.value ? (alarm.value?.point.id ?? null) : null)),
  range,
  computed(() => sc.value?.id ?? null),
  context.seed,
);
const view = computed(() => {
  const h = trend.history.state.value;
  const a = alarm.value;
  if (h.status !== "ready" || !a) return null;
  const window = { from: Date.parse(h.value.from), to: Date.parse(h.value.to) };
  const i = trend.intervals.state.value;
  const series = toSeries(h.value);
  const thresholds = episode.value?.thresholds ?? null;
  const limits = limitSegments(i.status === "ready" ? i.value : null, window, thresholds);
  return {
    window,
    series,
    limits,
    stepMs: h.value.bucket_width_ms,
    rate: ratePerHour(series, h.value.bucket_width_ms),
    sentence: trendSentence(
      a.point.name,
      rangeLabel,
      series,
      limits,
      limitsCut(i.status === "ready" ? i.value : null),
    ),
  };
});

useMobileHeader(() => {
  const a = alarm.value;
  const since = a?.first_crossed_at
    ? ` ${formatRelative(new Date(a.first_crossed_at), now.value)}`
    : "";
  return {
    title: a
      ? `${a.point.subsystem ?? "Point"} ${conditionWords(episode.value?.source_state ?? null) ?? "out of limits"}`
      : (sc.value?.name ?? "Spacecraft"),
    context: `${a ? `Alarm${since}` : "Spacecraft"} · ${scope.value.mission.name}`,
    back: { name: "ops.alarms" },
  };
});
</script>

<template>
  <div class="flex flex-col gap-3">
    <template v-if="notFound">
      <h1 class="m-0 font-display text-[22px] font-bold tracking-id uppercase">
        Spacecraft not found
      </h1>
      <ApCallout tone="caution"
        >No spacecraft with SCID {{ route.params.scId }} in {{ scope.mission.name }}.</ApCallout
      >
    </template>
    <ApRemote
      v-else
      :state="fleet.state.value"
      loading-label="LOADING SPACECRAFT…"
      @retry="fleet.refetch"
    >
      <template v-if="sc">
        <ApRemote
          :state="alarms.state.value"
          loading-label="LOADING ALARM…"
          @retry="alarms.refetch"
        >
          <MobileAlarmPanel
            v-if="alarm"
            :sc="sc"
            :alarm="alarm"
            :episode="episode"
            :history="trend.history.state.value"
            :view="view"
            :range-label="rangeLabel"
            :sisters="sisterLine"
            @retry="trend.history.refetch"
          />
          <template v-else>
            <h1 class="m-0 font-display text-[22px] font-bold tracking-id uppercase">
              {{ sc.name }}
            </h1>
            <ApCallout tone="nominal"
              >No active alarm on {{ sc.name }}. It may have cleared since you were
              paged.</ApCallout
            >
          </template>
        </ApRemote>
        <ApPanel index="T" title="Timing" flush>
          <p v-if="sc.in_contact" class="m-0 px-4 py-3 font-mono text-[28px] text-readout">
            In contact
          </p>
          <div v-else-if="sc.next_aos_at" class="flex flex-col gap-1 px-4 py-3">
            <span class="ap-label">Next AOS</span>
            <span class="font-mono text-[28px] text-readout tabular">{{
              formatCountdown(new Date(sc.next_aos_at), now)
            }}</span>
          </div>
          <ApEmptyState
            v-else
            state="off"
            headline="No pass booked"
            sentence="No upcoming contact is booked for this spacecraft. Check Contacts on a desktop."
          />
        </ApPanel>
        <YourGoBlock :mission-id="missionId" :go="yourGo" :name-of="nameOf" />
        <EpisodeBar
          v-if="episode"
          :episode="episode"
          :permissions="permissions"
          layout="stacked"
          @changed="refreshEpisode"
        />
      </template>
    </ApRemote>
    <p class="m-0 pt-2 text-center font-mono text-xs text-text-4 uppercase">
      New uplink sequences are desktop only, by design
    </p>
  </div>
</template>

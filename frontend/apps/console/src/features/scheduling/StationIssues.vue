<script setup lang="ts">
import { computed } from "vue";
import {
  ApButton,
  ApStatusMark,
  plural,
  craftName,
  formatHourMinuteRange,
  formatHourMinute,
} from "@/ui";
import { stationCode, type PlanDetail } from "./api/index.ts";
import type { SpacecraftName } from "./names.ts";
import type { StationHits, UnavailablePass } from "./unavailable.ts";

/**
 * D · station issues (ux U26): a drafted pass inside an outage/maintenance window is a conflict
 * (Remove, or look for another window); inside a degraded window it's at risk (no block).
 */
const props = defineProps<{
  plan: PlanDetail;
  hits: StationHits;
  nameOf: (id: string | null) => SpacecraftName | null;
  editable: boolean;
  busy: boolean;
}>();
defineEmits<{ remove: [snapshotId: string]; focus: [spacecraftId: string] }>();

type Group = { key: string; blocking: boolean; hits: UnavailablePass[] };
const groups = computed<Group[]>(() => {
  const map = new Map<string, Group>();
  for (const [list, blocking] of [
    [props.hits.blocking, true],
    [props.hits.atRisk, false],
  ] as const)
    for (const h of list) {
      const key = h.windowId ?? `${h.kind}:${h.snapshotId}`;
      const g = map.get(key) ?? { key, blocking, hits: [] };
      g.hits.push(h);
      map.set(key, g);
    }
  return [...map.values()].sort((a, b) => Number(b.blocking) - Number(a.blocking));
});
const passOf = (id: string) => props.plan.passes.find((p) => p.snapshot_id === id) ?? null;
const timeOrOpen = (t: string | null) => (t ? formatHourMinute(t) : "open-ended");
/** B7 (ux on #588; U107's commas): a row's buttons are named by their pass: "Remove, EARENDIL-12, 17:00Z". */
const rowName = (id: string) => {
  const p = passOf(id);
  return `${craftName(props.nameOf(p?.spacecraft_id ?? null)?.name)}, ${timeOrOpen(p?.starts_at ?? null)}`;
};
function headline(g: Group): string {
  const first = g.hits[0];
  if (!first) return "";
  const p = passOf(first.snapshotId);
  const code = p ? stationCode(p.station) : "Station";
  const w = first.window;
  const span = w
    ? w.to
      ? ` ${formatHourMinuteRange(w.from, w.to)}`
      : ` from ${timeOrOpen(w.from)}, no end reported`
    : "";
  return g.blocking
    ? `${code} is down${span} (${first.kind || "unavailable"}) · ${plural(g.hits.length, "drafted pass", "drafted passes")} ${g.hits.length === 1 ? "falls" : "fall"} in it`
    : `${code} is degraded${span} · ${plural(g.hits.length, "pass", "passes")} may lose data`;
}
const reportedAfter = (g: Group) => {
  const at = g.hits[0]?.window?.reported_at;
  return at && Date.parse(at) > Date.parse(props.plan.updated_at)
    ? `Reported ${formatHourMinute(at)}, after this draft.`
    : null;
};
</script>

<template>
  <section v-if="groups.length > 0" aria-label="Station issues" class="mb-4 flex flex-col gap-2">
    <div
      v-for="g in groups"
      :key="g.key"
      class="flex flex-col gap-1.5 px-3 py-2.5"
      :class="g.blocking ? 'bg-[var(--apogee-wash-crit)]' : 'bg-[var(--apogee-wash-caution)]'"
    >
      <p class="m-0 flex items-start gap-2 text-md text-readout">
        <ApStatusMark :state="g.blocking ? 'crit' : 'caution'" class="mt-1.5" />
        <span>{{ headline(g) }}</span>
      </p>
      <p v-if="reportedAfter(g)" class="m-0 font-mono text-xs text-text-3 uppercase">
        {{ reportedAfter(g) }}
      </p>
      <ul class="m-0 flex list-none flex-col gap-1 p-0">
        <li
          v-for="h in g.hits"
          :key="h.snapshotId"
          class="flex flex-wrap items-center gap-2 font-mono text-sm"
        >
          <span class="flex-1 text-text-2">
            {{ craftName(nameOf(passOf(h.snapshotId)?.spacecraft_id ?? null)?.name) }}
            {{ timeOrOpen(passOf(h.snapshotId)?.starts_at ?? null) }}
          </span>
          <template v-if="editable && g.blocking">
            <ApButton
              size="compact"
              :disabled="busy"
              disabled-reason="Working…"
              :aria-label="`Other windows, ${rowName(h.snapshotId)}`"
              @click="$emit('focus', passOf(h.snapshotId)?.spacecraft_id ?? '')"
              >Other windows</ApButton
            >
            <!-- A7 (#244): a locked pass (a repair keeps it booked) offers no Remove, as SelectedPanel. -->
            <ApButton
              v-if="passOf(h.snapshotId)?.locked !== true"
              size="compact"
              :disabled="busy"
              disabled-reason="Working…"
              :aria-label="`Remove, ${rowName(h.snapshotId)}`"
              @click="$emit('remove', h.snapshotId)"
              >Remove</ApButton
            >
          </template>
        </li>
      </ul>
    </div>
  </section>
</template>

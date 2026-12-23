<script setup lang="ts">
import { computed, ref } from "vue";
import { RouterLink } from "vue-router";
import { ApStatusMark, useRowWindow } from "@/ui";
import AlarmAge from "./AlarmAge.vue";
import { conditionWords } from "./api/index.ts";
import { formatLimitLike, formatValue, withUnit } from "./format.ts";
import { craftOrMission, type AlarmListRow } from "./list.ts";

/** Alarms under 768px: two lines (spacecraft + severity; point · condition · value / limit · opened · owner). */
const props = defineProps<{ rows: readonly AlarmListRow[] }>();
defineEmits<{ toggle: [key: string] }>();
/**
 * Windowed like Fleet's phone list (R95: loaded pages stay in the list): only the rows in view plus
 * overscan render, each ROW_HEIGHT tall (name line 44 + two lines of the clamped detail + padding).
 */
const ROW_HEIGHT = 100;
const FIRST_PAINT = 20;
const list = ref<HTMLElement | null>(null);
const win = useRowWindow(
  list,
  computed(() => props.rows.length),
  ref({ rowHeight: ROW_HEIGHT }),
  ref(null),
);
const shown = computed(() => {
  const w = win.value ?? {
    start: 0,
    end: Math.min(props.rows.length, FIRST_PAINT),
    before: 0,
    after: Math.max(0, props.rows.length - FIRST_PAINT) * ROW_HEIGHT,
  };
  return { ...w, rows: props.rows.slice(w.start, w.end) };
});
const tint = (row: AlarmListRow) =>
  row.episode.severity === "critical" ? "text-crit-text" : "text-caution-text";
</script>

<template>
  <ul
    ref="list"
    class="m-0 list-none p-0"
    aria-label="Alarms"
    :style="{ paddingTop: `${shown.before}px`, paddingBottom: `${shown.after}px` }"
  >
    <li
      v-for="(row, i) in shown.rows"
      :key="row.key"
      :data-row-index="shown.start + i"
      :aria-posinset="shown.start + i + 1"
      :aria-setsize="rows.length"
      class="overflow-hidden border-t border-hairline px-4 py-1"
      :class="{ 'border-t-0': shown.start + i === 0 }"
      :style="{ height: `${ROW_HEIGHT}px` }"
    >
      <button
        v-if="row.group"
        type="button"
        class="flex min-h-11 w-full cursor-pointer items-center justify-between gap-3 border-0 bg-transparent p-0 text-left"
        :aria-expanded="row.group.expanded"
        @click="$emit('toggle', row.key)"
      >
        <span class="font-semibold text-readout"
          ><span aria-hidden="true" class="text-text-3">{{ row.group.expanded ? "▾" : "▸" }}</span>
          {{ row.episode.point.name }} ·
          {{ conditionWords(row.episode.source_state) ?? "out of limits" }}</span
        >
        <span class="text-md whitespace-nowrap text-text-3">{{ row.group.where }}</span>
      </button>
      <template v-else>
        <div
          class="flex min-h-11 items-center justify-between gap-3"
          :class="{ 'pl-4': row.member }"
        >
          <RouterLink
            v-if="row.sc"
            :to="{
              name: 'ops.spacecraft',
              params: { scId: row.sc.scid },
              query: { point: row.episode.point.id },
            }"
            class="inline-flex min-h-11 items-center font-semibold whitespace-nowrap text-readout no-underline"
            >{{ row.sc.name }}</RouterLink
          >
          <span v-else class="text-text-3">{{ craftOrMission(row.episode) }}</span>
          <span
            class="inline-flex items-center gap-2 text-md whitespace-nowrap capitalize"
            :class="tint(row)"
          >
            <ApStatusMark :state="row.episode.severity === 'critical' ? 'crit' : 'caution'" />{{
              row.episode.severity
            }}
          </span>
        </div>
        <p class="m-0 line-clamp-2 pb-1.5 text-md text-text-3">
          <span class="font-mono text-readout">{{ row.episode.point.name }}</span>
          · {{ conditionWords(row.episode.source_state) ?? "out of limits" }} ·
          <span class="font-mono" :class="tint(row)">{{
            withUnit(formatValue(row.episode.last_value), row.episode.point.unit) ?? "—"
          }}</span>
          <span class="font-mono text-text-4">
            /
            {{
              withUnit(
                formatLimitLike(row.limit, row.episode.last_value),
                row.episode.point.unit,
              ) ?? "—"
            }}</span
          >
          ·
          <AlarmAge class="font-mono" :at="row.episode.opened_at" />
          ·
          <span class="font-mono text-xs uppercase">{{ row.owner }}</span>
        </p>
      </template>
    </li>
  </ul>
</template>

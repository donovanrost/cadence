<script setup lang="ts">
import type { MissionId } from "@/api/index.ts";
import { computed, ref } from "vue";
import {
  FailureOutcomeCallout,
  failureOutcome,
  refreshConfigState,
  stageChange,
  type FailureOutcome,
} from "@/features/changes/index.ts";
import { ApButton, ApCallout, formatShort, craftLabel, craftName, useRowWindow } from "@/ui";
import { useSmallScreen } from "@/shell";
import type { ProfileField, ProfileOverride } from "./detail.ts";
import { overrideOp, valueText } from "./overrides.ts";
import { compositionInSentence, isComposed } from "@/features/catalog/composition.ts";

/** P3 rows: spacecraft · what differs · since · Reset (stages a spacecraft_override reset). */
const props = defineProps<{
  missionId: MissionId;
  overrides: readonly ProfileOverride[];
  /** The profile's fields, so a row reads "Catalog revision rev 4 instead of rev 3", not ids. */
  fields: readonly ProfileField[];
  canStage: boolean;
}>();
/**
 * A page at a time can add up to one per craft, so the rows are windowed like Fleet's phone list:
 * every row is ROW_HEIGHT tall (what differs reads in two lines at most, the full text on the
 * row's title), and only the rows in view plus overscan are in the page.
 */
const small = useSmallScreen();
/** On a phone the name and Reset share a line and the text takes the next two. */
const ROW_HEIGHT = computed(() => (small.value ? 104 : 64));
const FIRST_PAINT = 20;
const list = ref<HTMLElement | null>(null);
const win = useRowWindow(
  list,
  computed(() => props.overrides.length),
  computed(() => ({ rowHeight: ROW_HEIGHT.value })),
  ref(null),
);
const shown = computed(() => {
  const w = win.value ?? {
    start: 0,
    end: Math.min(props.overrides.length, FIRST_PAINT),
    before: 0,
    after: Math.max(0, props.overrides.length - FIRST_PAINT) * ROW_HEIGHT.value,
  };
  return { ...w, rows: props.overrides.slice(w.start, w.end) };
});
const busy = ref<string | null>(null);
const note = ref<string | null>(null);
const failure = ref<FailureOutcome | null>(null);
const fieldOf = (o: ProfileOverride) => props.fields.find((f) => f.path === o.path);
const key = (o: ProfileOverride) => `${o.spacecraft.id}:${o.path}`;

/** The row's sentence, whole, for the title of its clamped text. */
const rowText = (o: ProfileOverride) =>
  [
    `${fieldOf(o)?.label ?? "Other setting"} ${
      isComposed(o.composition)
        ? compositionInSentence(o.composition)
        : valueText(fieldOf(o), o.spacecraft_value)
    } instead of ${valueText(fieldOf(o), o.profile_value)}`,
    o.reason,
  ]
    .filter(Boolean)
    .join(" · ");

async function reset(o: ProfileOverride) {
  busy.value = key(o);
  note.value = null;
  failure.value = null;
  try {
    const result = await stageChange(props.missionId, {
      summary: `${craftName(o.spacecraft.name)} · reset ${fieldOf(o)?.label ?? o.path} to profile`,
      source: { surface: "profile_overrides" },
      ops: [overrideOp(o.spacecraft.id, o.path, null)],
    });
    if (result.ok) {
      note.value = `Reset staged for ${craftName(o.spacecraft.name)}. It applies with the change set.`;
      refreshConfigState(props.missionId);
    } else failure.value = failureOutcome(result.error, "staged");
  } finally {
    busy.value = null;
  }
}
</script>

<template>
  <ApCallout v-if="note" tone="info">{{ note }}</ApCallout>
  <FailureOutcomeCallout v-if="failure" :outcome="failure" />
  <ul
    ref="list"
    class="m-0 list-none p-0"
    :style="{ paddingTop: `${shown.before}px`, paddingBottom: `${shown.after}px` }"
  >
    <li
      v-for="(o, i) in shown.rows"
      :key="key(o)"
      :data-row-index="shown.start + i"
      :aria-posinset="shown.start + i + 1"
      :aria-setsize="overrides.length"
      class="grid grid-cols-[150px_minmax(0,1fr)_auto] items-center gap-3 overflow-hidden border-t border-hairline px-4 py-1 max-md:grid-cols-[minmax(0,1fr)_auto]"
      :class="{ 'border-t-0': shown.start + i === 0 }"
      :style="{ height: `${ROW_HEIGHT}px` }"
    >
      <RouterLink
        :to="{ name: 'setup.spacecraft.one', params: { spacecraftId: o.spacecraft.id } }"
        class="font-mono text-readout no-underline hover:underline max-md:hit-44"
        >{{ craftLabel(o.spacecraft) }}</RouterLink
      >
      <span
        class="line-clamp-2 text-md text-readout max-md:order-last max-md:col-span-2"
        :title="rowText(o)"
      >
        <!-- #308 (U25): a path with no field label reads "Other setting"; the path isn't shown. -->
        <span :class="fieldOf(o) ? 'text-text-2' : 'text-text-3'">{{
          fieldOf(o)?.label ?? "Other setting"
        }}</span>
        <!-- U109: a composed value reads "composition 3" where it reads "catalog rev 4". -->
        {{
          isComposed(o.composition)
            ? compositionInSentence(o.composition)
            : valueText(fieldOf(o), o.spacecraft_value)
        }}
        instead of
        {{ valueText(fieldOf(o), o.profile_value) }}
        <span v-if="o.reason" class="text-text-3"> · {{ o.reason }}</span>
        <span class="font-mono text-xs text-text-4">
          {{
            o.since_revision !== null
              ? ` since r${o.since_revision}`
              : o.set_at
                ? ` since ${formatShort(new Date(o.set_at))}`
                : ""
          }}</span
        >
        <span v-if="o.redundant" class="text-sm text-text-3"> · same as the profile now</span>
      </span>
      <ApButton
        v-if="canStage"
        size="compact"
        :disabled="busy !== null"
        disabled-reason="Staging…"
        @click="reset(o)"
        >Reset</ApButton
      >
    </li>
  </ul>
</template>

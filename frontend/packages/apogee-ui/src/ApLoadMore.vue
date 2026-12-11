<script setup lang="ts">
import { computed } from "vue";
import ApButton from "./ApButton.vue";
import { formatCount } from "./lib/format.ts";

/**
 * The footer of a list that loads a page at a time (ux U72): how many are shown, the Load more
 * button, and a failed load said next to it.
 *
 * - The count reads "40 of 312 alarms shown" (or "40 alarms shown" when the total is unknown).
 * - While loading, and on the last page, the button is disabled with its reason and stays in the
 *   tree: a disabled button keeps focus, so focus never drops to <body> (a11y A5).
 * - A failure is an alert that is always mounted, so it is announced when its words arrive; the
 *   rows stay. The caller clears `error` as the next load starts, so a repeat failure is said
 *   again (a11y B6).
 * - Where the new rows are, focus is the caller's: move it to the first new row if the list wants it.
 */
const props = withDefaults(
  defineProps<{
    /** How many are shown now; omit where the screen already says it above the list. */
    shown?: number | undefined;
    /** How many there are in all; omit when the server doesn't say. */
    total?: number | null | undefined;
    /** What the list holds, in flight words: "alarms", "spacecraft", "passes". */
    noun?: string | undefined;
    /** How the list is ordered, appended to the count: "worst first". */
    note?: string | undefined;
    /** The button's words; "Load older" for a log that reads backwards. */
    label?: string | undefined;
    /** Whether another page exists. */
    hasMore: boolean;
    /** A load is on its way. */
    busy?: boolean | undefined;
    /** Why the last load failed ("" when the reason is unknown); null when it didn't. */
    error?: string | null | undefined;
    /** Why the button is disabled on the last page. */
    endReason?: string | undefined;
  }>(),
  { label: "Load more", busy: false, error: null, endReason: "Nothing more to load" },
);
defineEmits<{ more: [] }>();

const count = computed(() => {
  if (props.shown === undefined) return "";
  const noun = props.noun ? ` ${props.noun}` : "";
  const of = props.total == null ? "" : ` of ${formatCount(props.total)}`;
  const note = props.note ? ` · ${props.note}` : "";
  return `${formatCount(props.shown)}${of}${noun} shown${note}`;
});
const failure = computed(() => {
  if (props.error === null) return "";
  const what = props.noun ? ` ${props.noun}` : "";
  return props.error === ""
    ? `Couldn't load more${what}.`
    : `Couldn't load more${what}: ${props.error}`;
});
</script>

<template>
  <div class="flex flex-wrap items-center gap-3 text-sm text-text-3">
    <span v-if="count">{{ count }}</span>
    <ApButton
      size="compact"
      :disabled="busy || !hasMore"
      :disabled-reason="busy ? 'Loading…' : endReason"
      @click="$emit('more')"
      >{{ label }}</ApButton
    >
    <span role="alert" class="text-caution-text">{{ failure }}</span>
  </div>
</template>

<script setup lang="ts">
import { onMounted, ref, useId, watch } from "vue";
import type { RemoteState } from "@/api/index.ts";
import { ApSheet } from "@/ui";
import type { SampleRead } from "./api.ts";
import SampleBody from "./SampleBody.vue";

/**
 * ux U80: the Sample aside. From 1100px it takes T1's column (360px) so the plot doesn't move; the
 * heading takes focus on open, and Esc or × closes it. Below 1100px it's a side sheet: a detail
 * sheet (a11y A3, #362), non-modal from 768px so the page stays usable, modal below.
 *
 * Picking another sample while it's open (`pick` changes) moves focus back into it, as opening
 * does, and Esc then returns focus to that last pick (the kit's `detail` sheet) when it's still on
 * the page, else to T1's search.
 */
const props = defineProps<{
  /** The picked sample (its id); a new one while open is a new pick. */
  pick: string;
  state: RemoteState<SampleRead>;
  title: string;
  atLabel: string | null;
  today: string;
  /** The page's craft, 'NAME (SCID n)', for a relayed sample's origin (#1078 E1a). */
  craft?: string | null;
  wide: boolean;
  /** Where focus lands on close (T1's search): the opener is on another tab. */
  returnFocus: () => HTMLElement | null;
}>();
const emit = defineEmits<{ close: []; retry: [] }>();
const heading = ref<HTMLElement | null>(null);
const sheet = ref<InstanceType<typeof ApSheet> | null>(null);
const titleId = useId();
const show = () => (props.wide ? heading.value?.focus() : sheet.value?.open());
onMounted(show);
watch(
  () => props.pick,
  (now, was) => {
    if (now !== was) show();
  },
  { flush: "post" },
);
const onKey = (e: KeyboardEvent) => {
  if (e.key === "Escape") emit("close");
};
</script>

<template>
  <section
    v-if="wide"
    class="flex min-h-0 flex-col overflow-hidden border border-hairline bg-panel"
    :aria-labelledby="titleId"
    @keydown="onKey"
  >
    <header class="flex flex-none items-center gap-3 border-b border-hairline px-4 py-2.5">
      <h2
        :id="titleId"
        ref="heading"
        tabindex="-1"
        class="m-0 min-w-0 flex-1 font-display text-base font-semibold tracking-title break-words text-text-2 uppercase"
      >
        {{ title }}
      </h2>
      <!-- The kit sheet's ✕ (ApSheet), named for what it closes (ux U80). -->
      <button
        type="button"
        aria-label="Close sample"
        class="-my-2 ml-auto flex size-9 flex-none cursor-pointer items-center justify-center border-0 bg-transparent text-xl text-text-3 hover:text-readout"
        @click="$emit('close')"
      >
        <span aria-hidden="true">✕</span>
      </button>
    </header>
    <div class="min-h-0 flex-1 overflow-auto">
      <SampleBody
        :state="state"
        :at-label="atLabel"
        :today="today"
        :craft="craft ?? null"
        @retry="$emit('retry')"
        @show-at="$emit('close')"
      />
    </div>
  </section>
  <ApSheet
    v-else
    ref="sheet"
    :title="title"
    placement="side"
    detail
    :return-focus="returnFocus"
    @closed="$emit('close')"
  >
    <SampleBody
      :state="state"
      :at-label="atLabel"
      :today="today"
      :craft="craft ?? null"
      @retry="$emit('retry')"
      @show-at="sheet?.close()"
    />
  </ApSheet>
</template>

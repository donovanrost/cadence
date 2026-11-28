<script setup lang="ts">
import { ref, useId } from "vue";
import { useDisclosure } from "@/shell/index.ts";
import { ApButton } from "@/ui";
import { anomalyKinds, type AnomalyKind } from "./api.ts";
import { kindWords } from "./words.ts";

/**
 * Telemetry › Protocol's Kind: a multi-select of the anomaly kinds' words (History's State filter
 * pattern). The chosen keys go in the URL as `?kind=` and to the read as `kind=`.
 */
const props = defineProps<{ chosen: readonly AnomalyKind[] }>();
const emit = defineEmits<{ kind: [keys: string | undefined] }>();
const root = ref<HTMLElement | null>(null);
const { open, toggle } = useDisclosure(root);
const listId = useId();
function flip(k: AnomalyKind) {
  const has = props.chosen.includes(k);
  const next = anomalyKinds.filter((x) => (x === k ? !has : props.chosen.includes(x)));
  emit("kind", next.length ? next.join(",") : undefined);
}
</script>

<template>
  <div ref="root" class="relative">
    <ApButton
      size="compact"
      variant="secondary"
      :aria-expanded="open ? 'true' : 'false'"
      :aria-controls="listId"
      @click="toggle"
      >Kind{{ chosen.length ? ` · ${chosen.length}` : "" }}</ApButton
    >
    <fieldset
      v-if="open"
      :id="listId"
      class="absolute top-full left-0 z-30 m-0 mt-1 flex max-h-[60vh] w-[360px] max-w-[90vw] flex-col overflow-auto border border-line bg-raised p-3"
    >
      <legend class="sr-only">Kind</legend>
      <label
        v-for="k in anomalyKinds"
        :key="k"
        class="flex min-h-11 cursor-pointer items-center gap-2 text-md text-readout"
      >
        <input
          type="checkbox"
          class="accent-[var(--color-readout)] [color-scheme:dark]"
          :checked="chosen.includes(k)"
          @change="flip(k)"
        />
        {{ kindWords(k) }}
      </label>
    </fieldset>
  </div>
</template>

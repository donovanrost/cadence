<script setup lang="ts">
import { onBeforeUnmount, onMounted } from "vue";
import { SpacecraftPicker } from "@/features/fleet/index.ts";
import { fetchScopeSpacecraft } from "../api.ts";

/**
 * Spacecraft scope for context-bound widgets (`?spacecraft=`). `[` / `]` step through the spacecraft the
 * view lists (the first by name and the selected one), unless focus is in a text field; not on phones
 * (`keys: false`).
 */
const props = withDefaults(
  defineProps<{ options: readonly { id: string; name: string }[]; keys?: boolean | undefined }>(),
  { keys: true },
);
const model = defineModel<string>({ required: true });
const DEFAULT = "";

function step(direction: -1 | 1) {
  const ids = props.options.map((o) => o.id);
  if (ids.length === 0) return;
  const at = ids.indexOf(model.value);
  const next =
    at < 0 ? (direction === 1 ? 0 : ids.length - 1) : (at + direction + ids.length) % ids.length;
  model.value = ids[next] ?? DEFAULT;
}
function onKey(event: KeyboardEvent) {
  if (!props.keys) return;
  const target = event.target;
  if (target instanceof HTMLElement && target.closest("input, textarea, select, [contenteditable]"))
    return;
  if (event.key === "[") step(-1);
  else if (event.key === "]") step(1);
}
onMounted(() => window.addEventListener("keydown", onKey));
onBeforeUnmount(() => window.removeEventListener("keydown", onKey));
</script>

<template>
  <!-- The scope search is the server's (QA-2316): any spacecraft of the mission, 20 at a time. -->
  <div v-if="options.length > 0" class="w-56 min-w-0 max-md:w-full">
    <SpacecraftPicker
      v-model="model"
      label="Spacecraft"
      hidden-label
      size="compact"
      mono
      clearable
      placeholder="Dashboard default"
      :fetcher="fetchScopeSpacecraft"
    />
  </div>
</template>

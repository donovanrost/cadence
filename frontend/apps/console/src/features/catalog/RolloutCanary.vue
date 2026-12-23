<script setup lang="ts">
import type { MissionId, SpacecraftId } from "@/api/index.ts";
import { computed, ref } from "vue";
import { SpacecraftPicker, useSpacecraftNames } from "@/features/fleet/index.ts";
import { ApChip, focusAfterRemove, craftLabel } from "@/ui";

/** C3 a few spacecraft first: the Compose C1 pattern (chips plus a searched "Add spacecraft"). */
const props = defineProps<{ missionId: MissionId }>();
const ids = defineModel<readonly string[]>({ required: true });
const missionId = computed(() => props.missionId);
/** The chosen craft are named by one lookup of their ids; the picker searches, never the fleet. */
const names = useSpacecraftNames(missionId, () => ids.value as readonly SpacecraftId[]);
const nameOf = (id: string) => {
  const found = names.nameOf(id as SpacecraftId);
  return found === null ? "Loading…" : craftLabel(found);
};
const chosen = computed(() => new Set(ids.value));
function add(id: string) {
  if (id && !chosen.value.has(id)) ids.value = [...ids.value, id];
}
// a11y A5: removing a chip takes its focused ×; land on the next chip's ×, else Add spacecraft.
const box = ref<HTMLElement | null>(null);
function remove(id: string) {
  const at = ids.value.indexOf(id);
  ids.value = ids.value.filter((x) => x !== id);
  void focusAfterRemove(box.value, 'button[aria-label^="Remove "]', at, () =>
    box.value?.querySelector("input"),
  );
}
</script>

<template>
  <div ref="box" class="flex flex-wrap items-center gap-2">
    <ApChip
      v-for="id in ids"
      :key="id"
      removable
      :remove-label="`Remove ${nameOf(id)}`"
      @remove="remove(id)"
      >{{ nameOf(id) }}</ApChip
    >
    <div class="w-64">
      <SpacecraftPicker
        model-value=""
        label="Add spacecraft"
        hidden-label
        mono
        placeholder="Add spacecraft…"
        :disabled-ids="chosen"
        disabled-reason="Already chosen"
        @update:model-value="add"
      />
    </div>
  </div>
</template>

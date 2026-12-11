<script setup lang="ts" generic="Id extends string">
import ApMenuButton from "./ApMenuButton.vue";
import ApMenuItem from "./ApMenuItem.vue";

/**
 * An items-driven ⋯ menu (design-language §6): `ApMenuButton` with one `ApMenuItem` per entry, for
 * the rows and headings whose actions are a plain list. A disabled item stays focusable and says
 * why, so 'It's already first.' is reachable by keyboard and read. A chosen item hands focus back
 * to the ⋯ first, so a sheet the action opens returns focus there when it closes. Anything richer
 * (links, headings, a form around an item) uses `ApMenuButton` and `ApMenuItem` directly.
 */
defineProps<{
  /** The trigger's accessible name ("Actions for Earendil"). */
  label: string;
  /** `disabled`: why the item can't run now, shown on it (ux: disabled reasons, not silence). */
  items: readonly { id: Id; label: string; disabled?: string | undefined }[];
  /** Which edge of the trigger the popup lines up with. */
  align?: "start" | "end";
}>();
const emit = defineEmits<{ select: [id: Id] }>();
</script>

<template>
  <ApMenuButton :label="label" :align="align ?? 'end'">
    <ApMenuItem
      v-for="item in items"
      :key="item.id"
      :disabled="item.disabled || undefined"
      @select="emit('select', item.id)"
      >{{ item.label }}</ApMenuItem
    >
  </ApMenuButton>
</template>

<script setup lang="ts">
import { computed } from "vue";
import { SpacecraftPicker } from "@/features/fleet/index.ts";
import { ApSegmented } from "@/ui";
import { fetchScopeSpacecraft } from "../api.ts";
import type { NewSpacecraft as SpacecraftChoice } from "./api.ts";

/**
 * New dashboard's Spacecraft (ux): one spacecraft (its default scope), chosen when viewing, or the
 * whole fleet. D4 (76ff5edc) stores a default only for `fixed`; the other two set none. The
 * spacecraft is picked by search (QA-2316), never defaulted to the first of a list.
 */
defineProps<{ error?: string | null | undefined }>();
const model = defineModel<SpacecraftChoice>({ required: true });
const mode = computed({
  get: () => model.value.mode,
  set: (m: SpacecraftChoice["mode"]) =>
    (model.value = m === "fixed" ? { mode: "fixed", spacecraft_id: "" } : { mode: m }),
});
const picked = computed({
  get: () => (model.value.mode === "fixed" ? model.value.spacecraft_id : ""),
  set: (id: string) => (model.value = { mode: "fixed", spacecraft_id: id }),
});
</script>

<template>
  <ApSegmented
    v-model="mode"
    label="Spacecraft"
    :options="[
      { value: 'fixed', label: 'One spacecraft' },
      { value: 'context', label: 'Chosen when viewing' },
      { value: 'fleet', label: 'Whole fleet' },
    ]"
  />
  <SpacecraftPicker
    v-if="mode === 'fixed'"
    v-model="picked"
    label="Which spacecraft"
    mono
    placeholder="Choose a spacecraft"
    :error="error"
    :fetcher="fetchScopeSpacecraft"
  />
</template>

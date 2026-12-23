<script setup lang="ts">
import type { MissionId } from "@/api/index.ts";
import { computed } from "vue";
import { SpacecraftPicker } from "@/features/fleet/index.ts";
import { profileSpacecraftSearch } from "@/features/spacecraft/index.ts";
import { ApSelect } from "@/ui";

/** Add override's target: a spacecraft on this profile (searched) and the field it overrides. */
const props = defineProps<{
  missionId: MissionId;
  profile: Readonly<{ id: string; name: string }>;
  fieldOptions: readonly Readonly<{ value: string; label: string }>[];
}>();
const spacecraft = defineModel<Readonly<{ id: string; name: string }> | null>("spacecraft", {
  required: true,
});
const path = defineModel<string>("path", { required: true });
const search = computed(() => profileSpacecraftSearch(props.profile.id, props.profile.name));
const spacecraftId = computed({
  get: () => spacecraft.value?.id ?? "",
  set: (id: string) => {
    if (id === "") spacecraft.value = null;
  },
});
</script>

<template>
  <div class="grid grid-cols-1 gap-4 md:grid-cols-2">
    <SpacecraftPicker
      v-model="spacecraftId"
      label="Spacecraft"
      mono
      required
      placeholder="Search this profile's spacecraft"
      :hint="`Only spacecraft on ${profile.name}`"
      :fetcher="search"
      @chosen="(sc) => (spacecraft = sc ? { id: sc.id, name: sc.name } : null)"
    />
    <ApSelect v-model="path" label="Field" :options="fieldOptions" />
  </div>
</template>

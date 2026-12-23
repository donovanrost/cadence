<script setup lang="ts">
import { computed } from "vue";
import type { RemoteState } from "@/api";
import type { Availability } from "./api/index.ts";
import { availabilityCutText } from "./availabilityCut.ts";

/** The line under a station-availability drawing when the reader cut the read (QA-2416). */
const props = defineProps<{ availability: RemoteState<Availability> | null | undefined }>();
const text = computed(() =>
  props.availability?.status === "ready" ? availabilityCutText(props.availability.value) : null,
);
</script>

<template>
  <p v-if="text" role="status" class="m-0 px-4 py-2 text-sm text-text-2">{{ text }}</p>
</template>

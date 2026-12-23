<script setup lang="ts">
import { computed } from "vue";
import { useNow } from "@/ui";
import { nextContact } from "@/features/fleet/index.ts";
import type { AlarmCraft } from "./list.ts";

/** The spacecraft's next contact as `T−` text; it ticks on its own, not with the table (QA-2408). */
const props = defineProps<{ sc: AlarmCraft | null }>();
const now = useNow();
const text = computed(() => (props.sc && nextContact(props.sc, now.value)) ?? "—");
</script>

<template>
  <span :class="sc?.in_contact ? 'text-readout' : 'text-text-3'">{{ text }}</span>
</template>

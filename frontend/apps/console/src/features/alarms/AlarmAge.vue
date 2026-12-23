<script setup lang="ts">
import { computed } from "vue";
import { formatAbsolute, formatCountdown, useNow } from "@/ui";

/**
 * How long ago an alarm opened. It reads the 1 Hz clock itself, so each second re-renders this one
 * `<time>` and not the table or list that holds it (QA-2408).
 */
const props = defineProps<{ at: string }>();
const now = useNow();
const opened = computed(() => new Date(props.at));
</script>

<template>
  <time :datetime="at" :title="formatAbsolute(opened)">{{ formatCountdown(opened, now) }}</time>
</template>

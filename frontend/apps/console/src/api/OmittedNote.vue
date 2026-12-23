<script setup lang="ts">
import { computed } from "vue";
import { formatCount } from "@/ui";
import { omittedOf } from "./decode.ts";

/**
 * QA-2416: the line a screen shows over a list the reader cut (`decoders.cut`): how many are
 * listed and how many are not, so a thinned list never reads as the whole. Draws nothing when
 * nothing was left out.
 */
const props = defineProps<{ list: readonly unknown[]; noun: string }>();
const omitted = computed(() => omittedOf(props.list));
</script>

<template>
  <p
    v-if="omitted > 0"
    role="status"
    class="border-b border-hairline px-3 py-2 text-sm text-text-2"
  >
    Showing the first {{ formatCount(list.length) }} of {{ formatCount(list.length + omitted) }}
    {{ noun }}. {{ formatCount(omitted) }} are not listed here.
  </p>
</template>

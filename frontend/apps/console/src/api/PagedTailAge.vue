<script setup lang="ts">
import { computed, onScopeDispose, shallowRef } from "vue";
import { formatHourMinute } from "@cadence/apogee-ui";

/**
 * Says how old the rows below the first page are, after a live refresh read only the first page
 * (QA-5202). Silent while they are younger than `after` ms. `tailReadAt` is `Paged.tailReadAt`.
 */
const props = withDefaults(defineProps<{ tailReadAt: Date | null; after?: number }>(), {
  after: 60_000,
});
const now = shallowRef(Date.now());
const timer = setInterval(() => (now.value = Date.now()), 15_000);
onScopeDispose(() => clearInterval(timer));
const stale = computed(
  () => props.tailReadAt !== null && now.value - props.tailReadAt.getTime() > props.after,
);
</script>

<template>
  <p v-if="stale && tailReadAt" role="status" class="m-0 text-xs text-caution-text">
    Rows below the first page as of {{ formatHourMinute(tailReadAt) }}. Load more or reload to
    refresh them.
  </p>
</template>

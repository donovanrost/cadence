<script setup lang="ts">
/**
 * B4 row sparkline: 80×24, the point's last 6 h on that sister, in the row's state (aria-hidden).
 * The line comes from the panel's one batched read (`useSisterSparks`); this only draws it.
 */
defineProps<{
  /** The polyline's `points`, or null while loading or when the sister has no samples. */
  points: string | null;
  tone: "crit" | "caution";
}>();
</script>

<template>
  <svg viewBox="0 0 80 24" class="h-6 w-20 flex-none" aria-hidden="true">
    <polyline
      v-if="points"
      :points="points"
      fill="none"
      stroke-width="1.25"
      vector-effect="non-scaling-stroke"
      :class="tone === 'crit' ? 'stroke-crit' : 'stroke-caution'"
    />
  </svg>
</template>

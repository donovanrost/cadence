<script setup lang="ts">
import { ApButton } from "@/ui";

/** P4 paging: the list is most recently changed first, so Newer goes back a page. */
defineProps<{ hasNewer: boolean; nextCursor: string | null; busy: boolean }>();
defineEmits<{ newer: []; older: [cursor: string] }>();
</script>

<template>
  <div class="flex gap-2 border-t border-hairline px-4 py-2.5">
    <ApButton
      size="compact"
      :disabled="busy || !hasNewer"
      :disabled-reason="busy ? 'Loading…' : 'First page'"
      @click="$emit('newer')"
      >Newer</ApButton
    >
    <ApButton
      size="compact"
      :disabled="busy || nextCursor === null"
      :disabled-reason="busy ? 'Loading…' : 'Last page'"
      @click="nextCursor !== null && $emit('older', nextCursor)"
      >Older</ApButton
    >
  </div>
</template>

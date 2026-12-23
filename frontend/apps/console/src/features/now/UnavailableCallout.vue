<script setup lang="ts">
import { ApButton, ApCallout } from "@/ui";
import { vocabularyText } from "@/api/index.ts";
import {
  SOURCE_WORDS,
  unavailableReason,
  unavailableWords,
  type UnavailableSource,
} from "./unavailable.ts";

/**
 * Sources the server could not read for this load. The queue is partial, so this sits at the top
 * of it and the all-clear is never shown beside it (the server's `meta.unavailable_sources`).
 */
defineProps<{ sources: readonly UnavailableSource[] }>();
defineEmits<{ retry: [] }>();
</script>

<template>
  <ApCallout v-if="sources.length > 0" tone="caution">
    <span class="flex flex-col gap-1">
      <span>{{ unavailableWords(sources) }}</span>
      <ul class="m-0 list-none p-0 text-xs text-text-3">
        <li v-for="s in sources" :key="vocabularyText(s.source, SOURCE_WORDS)">
          {{ vocabularyText(s.source, SOURCE_WORDS) }} {{ unavailableReason(s) }}
        </li>
      </ul>
    </span>
    <template #action>
      <ApButton size="compact" variant="ghost" @click="$emit('retry')">Retry</ApButton>
    </template>
  </ApCallout>
</template>

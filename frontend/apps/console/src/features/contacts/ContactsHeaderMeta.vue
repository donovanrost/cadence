<script setup lang="ts">
import { ApButton } from "@/ui";

/**
 * Contacts' header meta line and its booking buttons. QA-MS303: the meta takes its own line on a
 * phone, two lines high from the first paint, so it growing as the passes arrive moves nothing.
 */
defineProps<{ meta: string; canBook: boolean }>();
defineEmits<{ book: [] }>();
</script>

<template>
  <div class="flex flex-wrap items-center gap-3">
    <p
      data-testid="contacts-meta"
      class="m-0 font-mono text-sm text-text-3 uppercase max-md:min-h-[34px] max-md:basis-full"
    >
      {{ meta }}
    </p>
    <!-- Contacts.md: Book passes is a shortcut to Plan (single bookings come with L15). -->
    <ApButton size="compact" :to="{ name: 'ops.contacts.plan' }">Book passes</ApButton>
    <ApButton v-if="canBook" size="compact" variant="secondary" @click="$emit('book')"
      >Book a pass</ApButton
    >
  </div>
</template>

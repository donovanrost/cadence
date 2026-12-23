<script setup lang="ts">
import { ApPageHeader, ApPanel } from "@/ui";
</script>

<template>
  <div class="flex flex-col gap-3">
    <ApPageHeader label="Cadence" title="No missions yet" />
    <ApPanel>
      <p class="m-0 text-base text-text-3">
        Your account can't open any mission yet. Ask an organization admin to add you to one.
      </p>
    </ApPanel>
  </div>
</template>

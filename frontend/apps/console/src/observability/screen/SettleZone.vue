<script setup lang="ts">
import { injectScreenScope, provideScreenScope } from "./scope.ts";
import { zoneScope, type SettleGate } from "./settle.ts";

/** The reads of everything inside hold `gate` (see `createSettleGate`). Renders only its slot. */
const props = defineProps<{ gate: SettleGate }>();
// The gate of a zone never changes for its life: read once, like a provided value.
provideScreenScope(zoneScope(injectScreenScope(), props.gate));
</script>

<template>
  <slot />
</template>

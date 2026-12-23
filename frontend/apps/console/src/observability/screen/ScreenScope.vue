<script setup lang="ts">
import { onMounted, onUnmounted, watch } from "vue";
import { useConnection } from "@/live/socket.ts";
import { activeScreenTracker, provideScreenScope } from "./scope.ts";

/**
 * The region a screen renders in (around the RouterView). Reads and first frames started by
 * components below it count for the screen-ready mark; the shell's own reads (top bar, rail,
 * palette) are outside it and don't. Renders only its slot.
 */
const tracker = activeScreenTracker();
provideScreenScope(tracker?.scope ?? null);
const connection = useConnection();
watch(connection, (now) => tracker?.setConnection(now), { immediate: true });
let unmount: (() => void) | undefined;
onMounted(() => {
  unmount = tracker?.scopeMounted();
});
onUnmounted(() => unmount?.());
</script>

<template>
  <slot />
</template>

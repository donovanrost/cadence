<script setup lang="ts">
import { ApTabLinks } from "@/ui";

/** Ops › Telemetry's views (ux IA §06): Explore, Dashboards, and Protocol (#1211). */
defineProps<{ active: "explore" | "dashboards" | "protocol" }>();
const links = [
  { key: "explore", label: "Explore", to: { name: "ops.telemetry" } },
  { key: "dashboards", label: "Dashboards", to: { name: "ops.dashboards" } },
  { key: "protocol", label: "Protocol", to: { name: "ops.protocol" } },
] as const;
</script>

<template>
  <ApTabLinks :links="links" :active="active" label="Telemetry views" />
</template>

<script setup lang="ts">
import { computed } from "vue";
import { useRoute } from "vue-router";
import { paramText, useMissionScope } from "@/shell";
import SettleZone from "@/observability/screen/SettleZone.vue";
import { createSettleGate } from "@/observability/screen/settle.ts";
import { ApPageHeader, ApTabLinks, type ApTabLink } from "@/ui";
import RoutingRulesPanel from "./RoutingRulesPanel.vue";
import TransportEditor from "./TransportEditor.vue";
import TransportsPanel from "./TransportsPanel.vue";

/** Setup › Comms & routing (rail 05): Routing rules · Transports (ux U4). */
const route = useRoute();
const scope = useMissionScope();
const transportId = computed(() =>
  typeof paramText(route.params, "transportId") === "string" &&
  paramText(route.params, "transportId")
    ? paramText(route.params, "transportId")
    : null,
);
const active = computed(() => (route.name === "setup.comms.transports" ? "transports" : "routing"));
/** QA-2002: the editor's chained reads finish before the list is shown below it. */
const gate = createSettleGate();
const links: readonly ApTabLink[] = [
  { key: "routing", label: "Routing rules", to: { name: "setup.comms" } },
  { key: "transports", label: "Transports", to: { name: "setup.comms.transports" } },
];
</script>

<template>
  <div class="mx-auto flex w-full max-w-[1400px] flex-col gap-4">
    <ApPageHeader
      :label="`${scope.mission.name} · comms & routing`"
      title="Comms & routing"
      size="reading"
    />
    <ApTabLinks :links="links" :active="active" label="Comms sections" />
    <SettleZone v-if="active === 'transports' && transportId" :gate>
      <TransportEditor
        :key="transportId"
        :mission-id="scope.mission.id"
        :transport-id="transportId"
      />
    </SettleZone>
    <div
      v-if="active === 'transports'"
      v-show="!transportId || gate.settled.value"
      class="contents"
    >
      <TransportsPanel />
    </div>
    <RoutingRulesPanel v-else />
  </div>
</template>

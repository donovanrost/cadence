<script setup lang="ts">
import type { MissionId } from "@/api/index.ts";
import { computed, ref, watch } from "vue";
import { decoders } from "@/api";
import { ApEmptyState, ApPanel, formatCount, refocusFirst } from "@/ui";
import type { DataSource } from "./api/index.ts";
import BindingsTable from "./BindingsTable.vue";
import BindingHistorySheet from "./BindingHistorySheet.vue";
import BindingSwitchSheet from "./BindingSwitchSheet.vue";
import PlatformSwitchSheet from "./PlatformSwitchSheet.vue";
import { ADMIN_ONLY } from "./platform.ts";
import { usePlatformSwitch } from "./usePlatformSwitch.ts";
import type { SourceBinding } from "./writes.ts";

/**
 * S2 · which logical sources read from this source. W3 switches a mission's own binding; a
 * platform-wide one (U53, #90) only a platform admin in admin mode, through the danger sheet.
 */
const props = defineProps<{
  missionId: MissionId;
  bindings: readonly SourceBinding[];
  sources: readonly DataSource[];
  editable: boolean;
}>();
const emit = defineEmits<{ done: [note: { tone: "nominal" | "crit"; text: string }] }>();
const platformAdmin = usePlatformSwitch();
const canSwitch = (b: SourceBinding) => (b.shared === true ? platformAdmin.value : props.editable);
const nameOf = (id: string) => props.sources.find((s) => s.id === id)?.display_name ?? id;
const lockedPlatform = computed(() =>
  props.bindings.some((b) => b.shared === true && !canSwitch(b)),
);
const own = ref<InstanceType<typeof BindingSwitchSheet> | null>(null);
const platform = ref<InstanceType<typeof PlatformSwitchSheet> | null>(null);
const history = ref<InstanceType<typeof BindingHistorySheet> | null>(null);
function openSwitch(b: SourceBinding) {
  if (b.shared === true) platform.value?.open(b);
  else own.value?.open(b);
}
// a11y A5: switching a binding away removes its row and the menu the sheet returned focus to;
// once the bindings re-read, land on a remaining row menu, else the panel's heading.
let settle = false;
watch(
  () => props.bindings,
  () => {
    if (!settle) return;
    settle = false;
    const panel = document.querySelector<HTMLElement>("[data-source-bindings]");
    refocusFirst(
      panel?.querySelector<HTMLElement>("[data-binding-actions] button"),
      panel?.querySelector<HTMLElement>("h2"),
    );
  },
  { flush: "post" },
);
const relay = (n: { tone: "nominal" | "crit"; text: string }) => {
  if (n.tone === "nominal") settle = true;
  emit("done", n);
};
</script>

<template>
  <ApPanel index="S2" title="Bindings" flush data-source-bindings>
    <ApEmptyState
      v-if="bindings.length === 0"
      state="off"
      headline="Nothing reads from it"
      sentence="No logical source is bound to this source."
    />
    <BindingsTable
      v-else
      :rows="bindings"
      :can-switch="canSwitch"
      :reads="(b) => ({ label: nameOf(b.data_source_id) })"
      @switch="openSwitch"
      @history="history?.open($event)"
    />
    <p
      v-if="decoders.omittedOf(bindings) > 0"
      role="status"
      class="m-0 border-t border-hairline px-4 py-2 text-sm text-text-2"
    >
      Showing the first {{ formatCount(bindings.length) }} of
      {{ formatCount(bindings.length + decoders.omittedOf(bindings)) }} bindings.
      {{ formatCount(decoders.omittedOf(bindings)) }} are not listed here.
    </p>
    <p v-if="lockedPlatform" class="m-0 px-4 py-2 text-sm text-text-3">{{ ADMIN_ONLY }}</p>
  </ApPanel>
  <BindingSwitchSheet ref="own" :mission-id="missionId" :sources="sources" @done="relay" />
  <PlatformSwitchSheet ref="platform" :mission-id="missionId" :sources="sources" @done="relay" />
  <BindingHistorySheet ref="history" :mission-id="missionId" />
</template>

<script setup lang="ts">
import type { MissionId } from "@/api/index.ts";
import { computed } from "vue";
import { RouterLink } from "vue-router";
import { ApTag } from "@/ui";
import { useCommandAccess } from "@/features/commands/index.ts";
import type { Pass } from "./api/index.ts";
import { noRecoverText, readinessTag, reasonKey, reasonLink, recoverable } from "./readiness.ts";
import RecoverUplink from "./RecoverUplink.vue";

/** U33: a pass's uplink readiness in the drawer ("Uplink ready" too); Recover while blocked or recovering. */
const props = defineProps<{ missionId: MissionId; pass: Pass }>();
defineEmits<{ changed: [] }>();
const readiness = computed(() => {
  const r = props.pass.uplink_readiness;
  if (!r) return null;
  const tag = readinessTag(r, "drawer", {
    provider: props.pass.source.provider_name,
    los: props.pass.ends_at,
  });
  return { ...r, tag, link: reasonLink(r.reason) };
});
// Recover is operate_mission, the same policy as abort (DECISIONS #42).
const access = useCommandAccess();
</script>

<template>
  <div v-if="readiness?.tag" class="flex flex-col gap-2">
    <div class="flex flex-wrap items-center gap-2">
      <ApTag :state="readiness.tag.state" :label="readiness.tag.label" />
      <span v-if="readiness.tag.sentence" class="text-sm text-text-2">{{
        readiness.tag.sentence
      }}</span>
      <RouterLink
        v-if="readiness.link"
        :to="readiness.link.to"
        class="max-md:hit-44 text-sm text-readout underline hover:text-bright"
        >{{ readiness.link.label }}</RouterLink
      >
    </div>
    <p
      v-if="
        readiness.state === 'blocked' &&
        !recoverable(readiness.reason) &&
        noRecoverText(readiness.reason)
      "
      class="m-0 text-sm text-text-2"
    >
      {{ noRecoverText(readiness.reason) }}
    </p>
    <RecoverUplink
      v-else-if="readiness.state === 'blocked' && recoverable(readiness.reason)"
      :mission-id="missionId"
      :pass-id="pass.id"
      :recovering="false"
      :can-recover="access.abort"
      @changed="$emit('changed')"
    />
    <!-- U33 amendment 2: the raw key lives here only, never in the copy. -->
    <details v-if="readiness.reason" class="text-xs text-text-3">
      <summary class="cursor-pointer font-mono uppercase">Technical details</summary>
      <p class="m-0 pt-1 font-mono">reason: {{ reasonKey(readiness.reason) }}</p>
    </details>
  </div>
</template>

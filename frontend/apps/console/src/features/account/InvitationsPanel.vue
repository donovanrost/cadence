<script setup lang="ts">
import { ref } from "vue";
import { useRemoteQuery } from "@/api";
import { ApCallout, ApPanel } from "@/ui";
import OmittedNote from "@/api/OmittedNote.vue";
import InvitationRow from "./InvitationRow.vue";
import { fetchMyInvitations } from "./api.ts";

/** People.md Account: pending invitations to other organizations, shown first, only when there are any. */
const list = useRemoteQuery(() => true as const, fetchMyInvitations);
const note = ref<{ text: string; failed: boolean } | null>(null);
function changed(text: string | null, failed: boolean) {
  note.value = text === null ? null : { text, failed };
  list.refetch();
}
</script>

<template>
  <ApCallout v-if="note" tone="info" :role="note.failed ? 'alert' : 'status'">{{
    note.text
  }}</ApCallout>
  <ApPanel
    v-if="list.state.value.status === 'ready' && list.state.value.value.length > 0"
    index="A0"
    title="Invitations"
    :meta="`${list.state.value.value.length} pending`"
    flush
  >
    <ul class="m-0 list-none p-0">
      <InvitationRow
        v-for="i in list.state.value.value"
        :key="i.id"
        :invitation="i"
        @changed="changed"
      />
    </ul>
    <OmittedNote :list="list.state.value.value" noun="invitations" />
  </ApPanel>
</template>

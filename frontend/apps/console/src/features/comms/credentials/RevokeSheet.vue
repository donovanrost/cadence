<script setup lang="ts">
import { computed, ref, useId } from "vue";
import { ApButton, ApCallout, ApSelect, ApSheet } from "@/ui";
import {
  revokeCredential,
  revokeReasons,
  type CredentialKey,
  type Generation,
  type RevokeReason,
} from "./api.ts";
import { credentialFailure, REVOKE_REASON_WORDS } from "./words.ts";

/**
 * Revoke one certificate (by fingerprint) or retire the transport's credential for good
 * (`target: "binding"`). Revoking the current certificate ends the overlap too, unless the
 * person keeps the previous one, which a compromise never allows (setup.md).
 */
const props = defineProps<{ credentialKey: CredentialKey; transportName: string }>();
const emit = defineEmits<{ changed: [] }>();
const sheet = ref<InstanceType<typeof ApSheet> | null>(null);
const keepReason = useId();
/** null: the whole transport's credential. */
const target = ref<Generation | null>(null);
const reason = ref<RevokeReason>("operator_requested");
const keepPrevious = ref(false);
const busy = ref(false);
const failure = ref<string | null>(null);
const reasonOptions = revokeReasons.map((r) => ({ value: r, label: REVOKE_REASON_WORDS[r] }));
const isCurrent = computed(() => target.value?.state === "current");
const compromise = computed(() => reason.value === "suspected_compromise");
const consequence = computed(() => {
  if (target.value === null)
    return `${props.transportName} can never enroll a certificate again, and every certificate it has stops being accepted now. To use mutual TLS later, add a new transport.`;
  if (!isCurrent.value)
    return "The provider's deliveries with this certificate are refused from now on.";
  return keepPrevious.value && !compromise.value
    ? "The provider's deliveries with this certificate are refused from now on. The previous certificate stays accepted until its overlap ends."
    : "The provider's deliveries with this certificate, and with the previous one, are refused from now on. Rotate first if the provider needs to keep delivering.";
});

function open(generation: Generation | null) {
  target.value = generation;
  reason.value = generation === null ? "retired_binding" : "operator_requested";
  keepPrevious.value = false;
  failure.value = null;
  busy.value = false;
  sheet.value?.open();
}
async function revoke() {
  if (busy.value) return;
  busy.value = true;
  failure.value = null;
  try {
    const t = target.value;
    const r = await revokeCredential(
      props.credentialKey,
      t === null
        ? { binding: true }
        : {
            fingerprint: t.fingerprint,
            keepPrevious: isCurrent.value && !compromise.value && keepPrevious.value,
          },
      reason.value,
    );
    if (r.ok) {
      emit("changed");
      sheet.value?.close();
      return;
    }
    const f = credentialFailure(r.error, "revoke");
    failure.value = f.sentence;
    if (f.reread) emit("changed");
  } finally {
    busy.value = false;
  }
}
defineExpose({ open });
</script>

<template>
  <ApSheet
    ref="sheet"
    :title="target === null ? `Retire ${transportName}'s credential?` : 'Revoke this certificate?'"
    width="narrow"
    initial-focus="select"
  >
    <div class="flex flex-col gap-3">
      <ApCallout :tone="target === null ? 'crit' : 'caution'">{{ consequence }}</ApCallout>
      <ApSelect v-model="reason" label="Reason" :options="reasonOptions" />
      <label v-if="isCurrent" class="flex items-center gap-2 text-md text-readout"
        ><input
          v-model="keepPrevious"
          type="checkbox"
          class="size-4"
          :disabled="compromise"
          :aria-describedby="compromise ? keepReason : undefined"
        />Keep the previous certificate until its overlap ends</label
      >
      <p v-if="isCurrent && compromise" :id="keepReason" class="m-0 text-sm text-text-3">
        A suspected compromise ends the overlap too.
      </p>
      <ApCallout v-if="failure" tone="crit" role="alert">{{ failure }}</ApCallout>
    </div>
    <template #footer>
      <ApButton variant="ghost" @click="sheet?.close()">Cancel</ApButton>
      <ApButton variant="danger" :disabled="busy" disabled-reason="Revoking…" @click="revoke">{{
        target === null ? "Retire credential" : "Revoke certificate"
      }}</ApButton>
    </template>
  </ApSheet>
</template>

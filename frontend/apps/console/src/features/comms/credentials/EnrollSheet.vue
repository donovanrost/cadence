<script setup lang="ts">
import { computed, ref } from "vue";
import { ApButton, ApCallout, ApSelect, ApSheet } from "@/ui";
import {
  issueCredential,
  rotateCredential,
  rotateReasons,
  type CredentialKey,
  type Issued,
  type RotateReason,
} from "./api.ts";
import CertificatesShown from "./CertificatesShown.vue";
import CsrField from "./CsrField.vue";
import { checkCsr, CSR_WORDS } from "./pem.ts";
import { credentialFailure, ROTATE_REASON_WORDS, rotateConsequence } from "./words.ts";

/**
 * Issue (no credential yet) or Rotate (`expectedGeneration`: the current one). Sends the CSR,
 * then shows the two certificates from the answer; the CSR text is dropped on close.
 */
const props = defineProps<{ credentialKey: CredentialKey; expectedGeneration: number | null }>();
const emit = defineEmits<{ changed: [] }>();
const rotating = computed(() => props.expectedGeneration !== null);
const sheet = ref<InstanceType<typeof ApSheet> | null>(null);
const csr = ref("");
const reason = ref<RotateReason>("scheduled_rotation");
const busy = ref(false);
const failure = ref<string | null>(null);
const result = ref<Issued | null>(null);
const reasonOptions = rotateReasons.map((r) => ({ value: r, label: ROTATE_REASON_WORDS[r] }));
const check = computed(() => checkCsr(csr.value));
const blocked = computed(() =>
  busy.value ? "Sending…" : check.value.ok ? null : CSR_WORDS[check.value.reason],
);
const expiresAt = computed(
  () => result.value?.credential.generations.find((g) => g.state === "current")?.expires_at ?? null,
);

function open() {
  csr.value = "";
  reason.value = "scheduled_rotation";
  failure.value = null;
  result.value = null;
  busy.value = false;
  sheet.value?.open();
}
async function send() {
  if (!check.value.ok || busy.value) return;
  busy.value = true;
  failure.value = null;
  try {
    const r =
      props.expectedGeneration === null
        ? await issueCredential(props.credentialKey, check.value.pem)
        : await rotateCredential(props.credentialKey, {
            csrPem: check.value.pem,
            expectedGeneration: props.expectedGeneration,
            reason: reason.value,
          });
    if (r.ok) {
      csr.value = "";
      result.value = r.value;
      emit("changed");
      return;
    }
    const f = credentialFailure(r.error, rotating.value ? "rotate" : "issue");
    failure.value = f.sentence;
    if (f.reread) emit("changed");
  } finally {
    busy.value = false;
  }
}
function close() {
  csr.value = "";
  result.value = null;
  sheet.value?.close();
}
defineExpose({ open });
</script>

<template>
  <ApSheet
    ref="sheet"
    :title="
      result
        ? 'Install the certificates at the provider'
        : rotating
          ? 'Rotate the client certificate'
          : 'Issue a client certificate'
    "
    initial-focus="textarea"
  >
    <CertificatesShown
      v-if="result"
      :certificate="result.certificate_pem"
      :issuer="result.issuer_certificate_pem"
      :expires-at="expiresAt"
    />
    <div v-else class="flex flex-col gap-3">
      <p class="m-0 text-md text-text-2">
        {{
          rotating
            ? "Cadence signs a new certificate for a fresh key the provider made."
            : "Cadence signs a certificate the provider presents when it delivers to this transport."
        }}
        It's valid for up to 30 days.
      </p>
      <ApSelect v-if="rotating" v-model="reason" label="Reason" :options="reasonOptions" />
      <ApCallout v-if="rotating" :tone="reason === 'suspected_compromise' ? 'crit' : 'info'">{{
        rotateConsequence(reason)
      }}</ApCallout>
      <CsrField v-model="csr" />
    </div>
    <ApCallout v-if="failure" tone="crit" role="alert" class="mt-3">{{ failure }}</ApCallout>
    <template #footer>
      <ApButton v-if="result" variant="primary" @click="close">Done</ApButton>
      <template v-else>
        <ApButton variant="ghost" @click="close">Cancel</ApButton>
        <ApButton
          :variant="rotating && reason === 'suspected_compromise' ? 'danger' : 'primary'"
          :disabled="blocked !== null"
          :disabled-reason="blocked ?? undefined"
          @click="send"
          >{{ rotating ? "Rotate" : "Issue certificate" }}</ApButton
        >
      </template>
    </template>
  </ApSheet>
</template>

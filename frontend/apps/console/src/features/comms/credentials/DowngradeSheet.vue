<script setup lang="ts">
import { computed, ref } from "vue";
import { useRemoteQuery } from "@/api";
import { firstOfText } from "@/api/omittedText.ts";
import { ApButton, ApCallout, ApRemote, ApSelect, ApSheet } from "@/ui";
import { EGRESS_NOT_READY, egressReady, type DeliveryChoice } from "../provider-options.ts";
import { fetchProviderOptions } from "../api.ts";
import {
  downgradeReasons,
  downgradeTransport,
  type CredentialKey,
  type DowngradeReason,
} from "./api.ts";
import { credentialFailure, DOWNGRADE_REASON_WORDS } from "./words.ts";

/**
 * Downgrade to plaintext (#1105, setup.md): a new transport version on one of the provider's
 * plaintext delivery profiles (#1257's `delivery_auth`), which must give the addresses the
 * provider connects from. Offered only while the transport uses mutual TLS.
 */
const props = defineProps<{
  credentialKey: CredentialKey;
  transportName: string;
  transportVersion: number;
  serviceProfileId: string | null;
}>();
const emit = defineEmits<{ changed: [] }>();
const sheet = ref<InstanceType<typeof ApSheet> | null>(null);
const opened = ref(false);
const options = useRemoteQuery(
  () =>
    opened.value
      ? {
          missionId: props.credentialKey.missionId,
          providerId: props.credentialKey.providerId,
          serviceProfileId: props.serviceProfileId,
          deliveryProfileId: null,
        }
      : null,
  fetchProviderOptions,
);
const delivery = ref("");
const reason = ref<DowngradeReason>("provider_compatibility");
const busy = ref(false);
const failure = ref<string | null>(null);
const reasonOptions = downgradeReasons.map((r) => ({ value: r, label: DOWNGRADE_REASON_WORDS[r] }));
const plaintext = (list: readonly DeliveryChoice[]) =>
  list.filter((c) => c.delivery_auth === "plaintext");
const deliveryOptions = (list: readonly DeliveryChoice[]) =>
  plaintext(list).map((c) =>
    egressReady(c)
      ? { value: c.id, label: c.name }
      : { value: c.id, label: `${c.name} (${EGRESS_NOT_READY})`, disabled: true },
  );
const chosen = computed(() =>
  options.state.value.status === "ready"
    ? (options.state.value.value.deliveries.find((c) => c.id === delivery.value) ?? null)
    : null,
);
const blocked = computed(() =>
  busy.value ? "Downgrading…" : chosen.value ? null : "Choose a plaintext delivery profile first.",
);

function open() {
  opened.value = true;
  delivery.value = "";
  reason.value = "provider_compatibility";
  failure.value = null;
  busy.value = false;
  sheet.value?.open();
}
async function downgrade() {
  const c = chosen.value;
  if (!c || busy.value) return;
  busy.value = true;
  failure.value = null;
  try {
    const r = await downgradeTransport(props.credentialKey, {
      expectedVersion: props.transportVersion,
      deliveryProfile: { id: c.id, version: c.version },
      reason: reason.value,
    });
    if (r.ok) {
      emit("changed");
      sheet.value?.close();
      return;
    }
    const f = credentialFailure(r.error, "downgrade");
    failure.value = f.sentence;
    if (f.reread) emit("changed");
  } finally {
    busy.value = false;
  }
}
defineExpose({ open });
</script>

<template>
  <ApSheet ref="sheet" :title="`Downgrade ${transportName} to plaintext?`" width="narrow">
    <div class="flex flex-col gap-3">
      <ApCallout tone="caution"
        >The provider's deliveries stop using mutual TLS. Cadence then accepts them only from the
        addresses the new delivery profile gives.</ApCallout
      >
      <ApRemote
        :state="options.state.value"
        loading-label="Loading the provider's delivery profiles…"
        @retry="options.refetch"
      >
        <template #default="{ value }">
          <p v-if="plaintext(value.deliveries).length === 0" class="m-0 text-md text-text-2">
            This provider has no plaintext delivery profile for this service. Ask the provider to
            add one.
          </p>
          <ApSelect
            v-else
            v-model="delivery"
            label="Plaintext delivery profile"
            placeholder="Choose…"
            :options="deliveryOptions(value.deliveries)"
            :hint="firstOfText(value.deliveries, 'delivery profiles')"
          />
        </template>
      </ApRemote>
      <ApSelect v-model="reason" label="Reason" :options="reasonOptions" />
      <ApCallout v-if="failure" tone="crit" role="alert">{{ failure }}</ApCallout>
    </div>
    <template #footer>
      <ApButton variant="ghost" @click="sheet?.close()">Cancel</ApButton>
      <ApButton
        variant="danger"
        :disabled="blocked !== null"
        :disabled-reason="blocked ?? undefined"
        @click="downgrade"
        >Downgrade to plaintext</ApButton
      >
    </template>
  </ApSheet>
</template>

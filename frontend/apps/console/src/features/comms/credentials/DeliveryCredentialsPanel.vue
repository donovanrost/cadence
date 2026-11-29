<script setup lang="ts">
import type { MissionId } from "@/api/index.ts";
import { computed, ref } from "vue";
import { useRemoteQuery } from "@/api";
import {
  ApButton,
  ApCallout,
  ApEmptyState,
  ApMenuButton,
  ApMenuItem,
  ApPanel,
  ApRemote,
  ApStatusMark,
  ApTable,
  formatAbsolute,
  useNow,
  type ApColumn,
} from "@/ui";
import type { DeliveryAuth } from "../provider-options.ts";
import { fetchDeliveryCredential, type CredentialKey, type Generation } from "./api.ts";
import DowngradeSheet from "./DowngradeSheet.vue";
import EnrollSheet from "./EnrollSheet.vue";
import RevokeSheet from "./RevokeSheet.vue";
import { generationView } from "./words.ts";

/**
 * T4 (#1105): a provider-managed transport's delivery credential, the client certificate the
 * provider presents over mutual TLS (setup.md › Provider delivery credentials). One read per
 * transport page; any mission operator reads it, and the writes show only with the server's
 * `delivery_credentials.manage` (#1257).
 */
const props = defineProps<{
  missionId: MissionId;
  providerId: string;
  transportId: string;
  transportName: string;
  transportVersion: number;
  /** How deliveries authenticate now (unknown: Downgrade isn't offered). */
  deliveryAuth: DeliveryAuth | "unrecognized";
  serviceProfileId: string | null;
}>();
/** The transport itself changed (a downgrade): its page reads it again. */
const emit = defineEmits<{ transportChanged: [] }>();
const key = computed((): CredentialKey => ({
  missionId: props.missionId,
  providerId: props.providerId,
  transportId: props.transportId,
}));
const read = useRemoteQuery(key, fetchDeliveryCredential);
const now = useNow();
const enroll = ref<InstanceType<typeof EnrollSheet> | null>(null);
const revoke = ref<InstanceType<typeof RevokeSheet> | null>(null);
const downgrade = ref<InstanceType<typeof DowngradeSheet> | null>(null);

const value = computed(() => (read.state.value.status === "ready" ? read.state.value.value : null));
const canManage = computed(() => value.value?.canManage === true);
const credential = computed(() => value.value?.credential ?? null);
const retired = computed(() => credential.value?.retired_at ?? null);
const current = computed(
  () => credential.value?.generations.find((g) => g.state === "current") ?? null,
);
/** Issue when nothing is issued; Rotate from the current generation; nothing once retired. */
const action = computed((): "issue" | "rotate" | null => {
  if (!canManage.value || value.value === null || retired.value) return null;
  if (credential.value === null) return "issue";
  return current.value ? "rotate" : null;
});
const canDowngrade = computed(() => canManage.value && props.deliveryAuth === "mtls");
const hasMenu = computed(
  () => canDowngrade.value || (canManage.value && credential.value && !retired.value),
);

const columns = computed((): readonly ApColumn[] => [
  { key: "generation", label: "Certificate" },
  { key: "state", label: "State" },
  { key: "expires", label: "Expires", mono: true },
  ...(canManage.value ? [{ key: "actions", label: "Actions", align: "end" as const }] : []),
]);
const revocable = (g: Generation) => canManage.value && !retired.value && g.state !== "revoked";
function transportChanged() {
  read.refetch();
  emit("transportChanged");
}
</script>

<template>
  <ApPanel index="T4" title="Delivery credentials">
    <template v-if="action || hasMenu" #header>
      <span class="ml-auto flex items-center gap-2">
        <ApButton v-if="action" size="compact" variant="primary" @click="enroll?.open()">{{
          action === "issue" ? "Issue certificate…" : "Rotate…"
        }}</ApButton>
        <ApMenuButton v-if="hasMenu" label="More delivery credential actions" align="end">
          <ApMenuItem v-if="canDowngrade" @click="downgrade?.open()"
            >Downgrade to plaintext…</ApMenuItem
          >
          <ApMenuItem v-if="credential && !retired" @click="revoke?.open(null)"
            >Retire this transport's credential…</ApMenuItem
          >
        </ApMenuButton>
      </span>
    </template>
    <ApRemote
      :state="read.state.value"
      loading-label="Loading delivery credentials…"
      @retry="read.refetch"
    >
      <template #default="{ value: v }">
        <div class="flex flex-col gap-3">
          <p v-if="!v.canManage" class="m-0 text-md text-text-3">
            Only an organization admin can change this transport's delivery credentials.
          </p>
          <ApEmptyState
            v-if="v.credential === null"
            headline="No client certificate yet"
            :sentence="
              v.canManage
                ? 'Issue one when the provider is ready to deliver over mutual TLS: it sends a certificate signing request, and Cadence signs it.'
                : 'An organization admin issues one when the provider is ready to deliver over mutual TLS.'
            "
            state="off"
          />
          <template v-else>
            <ApCallout v-if="v.credential.retired_at" tone="off"
              >This transport's credential was retired at
              {{ formatAbsolute(new Date(v.credential.retired_at)) }}. It can't enroll again: add a
              new transport to use mutual TLS.</ApCallout
            >
            <ApTable
              :columns="columns"
              :rows="v.credential.generations"
              :row-key="(g) => String(g.generation)"
              caption="Client certificates, newest first"
            >
              <template #cell-generation="{ row }">Generation {{ row.generation }}</template>
              <template #cell-state="{ row }">
                <span class="inline-flex items-center gap-2"
                  ><ApStatusMark :state="generationView(row, now.getTime()).state" />{{
                    generationView(row, now.getTime()).word
                  }}</span
                >
              </template>
              <template #cell-expires="{ row }">{{
                formatAbsolute(new Date(row.expires_at))
              }}</template>
              <template #cell-actions="{ row }">
                <ApMenuButton
                  v-if="revocable(row)"
                  :label="`Actions for generation ${row.generation}`"
                  align="end"
                >
                  <ApMenuItem @click="revoke?.open(row)">Revoke this certificate…</ApMenuItem>
                </ApMenuButton>
              </template>
            </ApTable>
            <details class="text-sm text-text-3">
              <summary class="cursor-pointer">Technical details</summary>
              <ul class="m-0 mt-1 flex list-none flex-col gap-0.5 p-0 font-mono text-xs break-all">
                <li v-for="g in v.credential.generations" :key="g.generation">
                  Generation {{ g.generation }} · SHA-256 {{ g.fingerprint }}
                </li>
                <li>Credential {{ v.credential.credential_ref }}</li>
              </ul>
            </details>
          </template>
        </div>
      </template>
    </ApRemote>
    <!-- Always mounted: a re-read that fails mustn't close a sheet showing new certificates. -->
    <EnrollSheet
      ref="enroll"
      :credential-key="key"
      :expected-generation="action === 'rotate' ? (current?.generation ?? null) : null"
      @changed="read.refetch"
    />
    <RevokeSheet
      ref="revoke"
      :credential-key="key"
      :transport-name="transportName"
      @changed="read.refetch"
    />
    <DowngradeSheet
      ref="downgrade"
      :credential-key="key"
      :transport-name="transportName"
      :transport-version="transportVersion"
      :service-profile-id="serviceProfileId"
      @changed="transportChanged"
    />
  </ApPanel>
</template>

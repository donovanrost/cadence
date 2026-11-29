<script setup lang="ts">
import { reactive } from "vue";
import { ApButton, ApCallout, formatAbsolute } from "@/ui";
import { pemHref } from "./pem.ts";

/**
 * The signed certificate and its issuer, from the answer only: held in this sheet, gone on close.
 * They're public, but the provider needs both installed before Cadence accepts its deliveries.
 */
const props = defineProps<{ certificate: string; issuer: string; expiresAt: string | null }>();
const pems = [
  { key: "certificate", label: "Client certificate", file: "client-certificate.pem" },
  { key: "issuer", label: "Issuer certificate", file: "issuer-certificate.pem" },
] as const;
const text = (key: PemKey) => (key === "certificate" ? props.certificate : props.issuer);
type PemKey = (typeof pems)[number]["key"];
/** Each Copy's outcome, said in a status that stays mounted (never a silent failure). */
const copied = reactive<Record<PemKey, "yes" | "failed" | null>>({
  certificate: null,
  issuer: null,
});
async function copy(key: PemKey) {
  try {
    await navigator.clipboard.writeText(text(key));
    copied[key] = "yes";
  } catch {
    copied[key] = "failed";
  }
}
const copyWords = (outcome: "yes" | "failed" | null) =>
  outcome === "yes"
    ? "Copied."
    : outcome === "failed"
      ? "Couldn't copy: download the file instead."
      : "";
</script>

<template>
  <div class="flex flex-col gap-3">
    <ApCallout tone="info"
      >Install both at the provider.{{
        expiresAt
          ? ` Cadence accepts this certificate until ${formatAbsolute(new Date(expiresAt))}.`
          : ""
      }}
      Download them now: this page doesn't keep them.</ApCallout
    >
    <section v-for="p in pems" :key="p.key" class="flex flex-col gap-1.5" :aria-label="p.label">
      <div class="flex items-center gap-2">
        <span class="ap-label flex-1">{{ p.label }}</span>
        <a
          :href="pemHref(text(p.key))"
          :download="p.file"
          class="text-sm text-readout underline hover:text-bright"
          >Download {{ p.file }}</a
        >
        <ApButton
          size="compact"
          :aria-label="`Copy the ${p.label.toLowerCase()}`"
          @click="copy(p.key)"
          >Copy</ApButton
        >
      </div>
      <pre
        class="m-0 max-h-40 overflow-auto border border-line bg-well p-3 font-mono text-xs text-readout"
        tabindex="0"
        >{{ text(p.key) }}</pre>
      <span
        role="status"
        class="text-sm"
        :class="copied[p.key] === 'failed' ? 'text-caution-text' : 'text-nominal-text'"
        >{{ copyWords(copied[p.key]) }}</span
      >
    </section>
  </div>
</template>

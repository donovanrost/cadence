<script setup lang="ts">
import { ref, watch } from "vue";
import { ApTextarea } from "@/ui";
import { checkCsr, CSR_MAX_BYTES, CSR_WORDS } from "./pem.ts";

/**
 * The provider's signing request, pasted or uploaded (read as text in the browser). A private
 * key is cleared the moment it's seen and never sent; the field says so.
 */
const csr = defineModel<string>({ required: true });
const keyRefused = ref(false);
const fileError = ref<string | null>(null);

watch(csr, (text) => {
  if (text === "") return;
  const checked = checkCsr(text);
  if (!checked.ok && checked.reason === "private_key") {
    csr.value = "";
    keyRefused.value = true;
  } else keyRefused.value = false;
});

async function choose(event: Event) {
  const input = event.target;
  const file = input instanceof HTMLInputElement ? input.files?.[0] : undefined;
  if (!(input instanceof HTMLInputElement) || !file) return;
  input.value = "";
  if (file.size > CSR_MAX_BYTES) {
    fileError.value = "That file is too big to be a signing request.";
    return;
  }
  try {
    fileError.value = null;
    csr.value = await file.text();
  } catch {
    fileError.value = "That file couldn't be read. Paste the signing request instead.";
  }
}
</script>

<template>
  <div class="flex flex-col gap-2">
    <ApTextarea
      v-model="csr"
      label="Certificate signing request"
      :rows="6"
      hint="From the provider, in PEM. Cadence never needs the private key."
      :error="keyRefused ? CSR_WORDS.private_key : fileError"
    />
    <label class="flex flex-col gap-1.5">
      <span class="ap-label">Or upload it</span>
      <input
        type="file"
        accept=".csr,.pem,.req,application/pkcs10,application/x-pem-file,text/plain"
        class="text-md text-text-3"
        @change="choose"
      />
    </label>
  </div>
</template>

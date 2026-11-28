<script setup lang="ts">
import type { MissionId } from "@/api/index.ts";
import { computed, onMounted, ref, useTemplateRef, watch } from "vue";
import { useRoute } from "vue-router";
import { isError, type ApiError } from "@/api";
import {
  FailureOutcomeCallout,
  failureOutcome,
  fieldErrors,
  previewOps,
  refreshConfigState,
  stageChange,
  useConfigState,
  useStageFailure,
  type FailureOutcome,
} from "@/features/changes/index.ts";
import { ApButton, ApField, ApTag } from "@/ui";
import type { ManagedSourceEndpoint } from "./detail.ts";
import {
  PROVIDER_NAME_ANCHOR,
  liveSentence,
  noEndpointSentence,
  otherProblems,
  providerNameAlreadyStaged,
  providerNameError,
  providerNameOp,
  providerNameSummary,
  readProviderName,
  stagedProviderName,
} from "./provider-name.ts";

/**
 * #1201 "Provider name for this spacecraft", in Routing: the name the ground provider knows the
 * craft by (its provider spacecraft reference). It shows the live value and any staged one, and
 * stages the `source_endpoint` update on the managed endpoint; review and apply are the change
 * set's. A dry run first puts a taken name on the field (it is refused at preview, not at stage).
 */
const props = defineProps<{
  missionId: MissionId;
  spacecraftName: string;
  endpoint: ManagedSourceEndpoint;
  /** Stage into the change set (the spacecraft page's gate). */
  canStage: boolean;
}>();
const config = useConfigState(props.missionId);
const ready = computed(() =>
  config.state.value.status === "ready" ? config.state.value.value : null,
);
const live = computed(() => props.endpoint.source_ref);
const staged = computed(() => stagedProviderName(ready.value?.change_set, props.endpoint.id));
const appliesWith = computed(() => (ready.value ? `r${ready.value.head.revision + 1}` : null));
/** What the field starts on: the staged name, else the live one. */
const current = computed(() => (staged.value ? staged.value.value : live.value) ?? "");

const draft = ref(current.value);
// A refetch moves the field along unless someone is typing in it.
watch(current, (next, previous) => {
  if (draft.value === previous) draft.value = next;
});
const fieldError = ref<string | null>(null);
const failure = useStageFailure([draft]);
watch(draft, () => (fieldError.value = null));
const busy = ref(false);
const unchanged = computed(() => draft.value.trim() === current.value);
const blocked = computed(() =>
  busy.value ? "Staging…" : unchanged.value ? "Type a new provider name first" : undefined,
);

async function stage() {
  if (busy.value || !props.endpoint.exists || unchanged.value) return;
  const read = readProviderName(draft.value);
  if (!read.ok) return void (fieldError.value = read.error);
  busy.value = true;
  failure.value = null;
  fieldError.value = null;
  const op = providerNameOp(props.endpoint.id, read.value);
  try {
    // A taken name passes stage and is refused at preview (#1196), so ask the dry run first and put
    // its source_ref error on the field. When it can't answer, stage anyway. Either way, review's own
    // preview still catches a name another change takes between this dry run and the stage.
    const dry = await previewOps(
      { missionId: props.missionId, ops: [op] },
      new AbortController().signal,
    );
    if (dry.ok) {
      const onField = providerNameError(dry.value, props.spacecraftName);
      if (onField) return void (fieldError.value = onField);
      const rest = otherProblems(dry.value);
      if (rest.length > 0)
        return void (failure.value = { changed: false, sentence: notStaged(rest) });
    }
    const r = await stageChange(props.missionId, {
      summary: providerNameSummary(props.spacecraftName, read.value),
      source: { surface: "spacecraft" },
      ops: [op],
    });
    if (!r.ok) return void refused(r.error);
    refreshConfigState(props.missionId);
  } finally {
    busy.value = false;
  }
}
const notStaged = (lines: readonly string[]) => ["Nothing was staged.", ...lines].join(" ");
/** U79: an error on the name sits on the field; anything else, and the outcome, in the callout. */
function refused(error: ApiError) {
  if (isError(error, "path_already_staged"))
    return void (failure.value = {
      changed: false,
      sentence: providerNameAlreadyStaged(props.spacecraftName),
      link: { label: "Open change set", to: { name: "setup.changes" } },
    } satisfies FailureOutcome);
  const split = fieldErrors(error, new Set(["source_ref"]));
  const onField = split?.onFields.source_ref;
  if (!split || onField === undefined)
    return void (failure.value = failureOutcome(error, "staged"));
  fieldError.value = onField;
  if (split.rest.length > 0)
    failure.value = { changed: false, sentence: notStaged(split.rest.map((e) => e.message)) };
}

/** Scheduling's "Set provider name" lands here (#1201): bring the section into view. */
const route = useRoute();
const section = useTemplateRef<HTMLElement>("section");
onMounted(() => {
  if (route.hash === `#${PROVIDER_NAME_ANCHOR}`) section.value?.scrollIntoView({ block: "start" });
});
const headingId = `${PROVIDER_NAME_ANCHOR}-heading`;
const reasonId = `${PROVIDER_NAME_ANCHOR}-reason`;
</script>

<template>
  <section
    :id="PROVIDER_NAME_ANCHOR"
    ref="section"
    :aria-labelledby="headingId"
    class="flex scroll-mt-4 flex-col gap-3 border-t border-hairline px-4 py-3"
  >
    <h3 :id="headingId" class="ap-label m-0">Provider name for this spacecraft</h3>
    <p v-if="!endpoint.exists" :id="reasonId" class="m-0 text-md text-caution-text">
      {{ noEndpointSentence(spacecraftName, canStage) }}
    </p>
    <template v-else>
      <div class="flex flex-col gap-1">
        <span class="text-sm text-text-3">Live</span>
        <span class="flex flex-wrap items-center gap-2">
          <span v-if="live !== null" class="font-mono text-base text-readout">{{ live }}</span>
          <ApTag v-else state="caution" label="Not set" />
          <span class="text-sm text-text-2">{{ liveSentence(spacecraftName, live) }}</span>
        </span>
      </div>
      <div role="status" class="flex flex-col gap-1 empty:hidden">
        <template v-if="staged">
          <span class="text-sm text-text-3">Staged</span>
          <span class="flex flex-wrap items-center gap-2">
            <span v-if="staged.value !== null" class="font-mono text-base text-readout">{{
              staged.value
            }}</span>
            <span v-else class="text-base text-readout">Cleared</span>
            <!-- U40: the revision keeps its lower-case r. -->
            <ApTag v-if="appliesWith" state="caution"
              >Staged · applies with <span class="normal-case">{{ appliesWith }}</span></ApTag
            >
          </span>
          <span class="flex flex-wrap items-center gap-2 text-sm text-text-2"
            >{{ staged.line }}. Nothing is live until the change set is applied.
            <ApButton size="compact" variant="ghost" :to="{ name: 'setup.changes' }"
              >Open change set</ApButton
            ></span
          >
        </template>
      </div>
    </template>
    <form v-if="canStage" class="flex flex-wrap items-end gap-3" novalidate @submit.prevent="stage">
      <div class="min-w-0 flex-[1_1_280px]">
        <ApField
          v-model="draft"
          label="Provider name"
          mono
          autocomplete="off"
          :error="fieldError"
          :disabled="!endpoint.exists"
          :described-by="endpoint.exists ? undefined : reasonId"
          :hint="endpoint.exists ? 'As the provider spells it, 1–200 characters.' : undefined"
        />
      </div>
      <ApButton
        type="submit"
        variant="primary"
        :disabled="!endpoint.exists || blocked !== undefined"
        :disabled-reason="endpoint.exists ? blocked : 'No source endpoint yet'"
        >Stage change</ApButton
      >
    </form>
    <FailureOutcomeCallout v-if="failure" :outcome="failure" tone="caution" />
  </section>
</template>

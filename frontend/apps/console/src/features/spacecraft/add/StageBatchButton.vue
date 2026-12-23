<script setup lang="ts">
import { computed, ref } from "vue";
import { useRouter } from "vue-router";
import {
  FailureOutcomeCallout,
  failureOutcome,
  invalidOpDetails,
  refreshConfigState,
  setRoomSentence,
  stageChange,
  useConfigState,
  type FailureOutcome,
} from "@/features/changes/index.ts";
import { useMissionScope } from "@/shell";
import { ApButton, focusFirstConnected, plural } from "@/ui";
import { useDraft } from "./context.ts";
import { clearDraft } from "./draft.ts";
import { batchChecks } from "./checks.ts";
import { batchOps, noGoReason } from "./stage.ts";

/** The commit: stage the whole batch as one change in the mission's open change set. */
const props = defineProps<{ canManage: boolean }>();
const { proposal, profiles } = useDraft();
const scope = useMissionScope();
const router = useRouter();
const busy = ref(false);
const failure = ref<FailureOutcome | null>(null);
const config = useConfigState(scope.value.mission.id);

const ready = computed(() => {
  const p = proposal();
  return p.status === "ready" ? p : null;
});
const ops = computed(() =>
  ready.value ? batchOps(ready.value.report.rows, profiles(), ready.value.profileId) : null,
);
const noGoCount = computed(() => {
  const r = ready.value;
  if (!r) return 0;
  const profile = profiles().find((p) => p.id === r.profileId) ?? null;
  return batchChecks(r.report, profile).filter((c) => c.verdict === "nogo").length;
});
const reason = computed((): string | null => {
  if (!props.canManage) return "Only mission operators can add spacecraft.";
  if (!ops.value) return "Complete the earlier steps first.";
  if (!ops.value.ok) {
    // ux audit S4: the count of the step's NO-GO checks; a batch refused for another reason (an
    // unknown profile name) keeps its own sentence rather than claim zero NO-GO checks.
    return noGoReason(noGoCount.value, ops.value.message);
  }
  // QA-12701: a set holds at most op_limit ops; say so before staging, with the numbers.
  const state = config.state.value;
  return setRoomSentence(
    state.status === "ready" ? state.value.change_set : null,
    ops.value.ops.length,
  );
});
const label = computed(() =>
  ready.value
    ? `Stage ${plural(ready.value.report.rows.length, "spacecraft", "spacecraft")}`
    : "Stage spacecraft",
);

/** a11y A5: Retry sits in the callout that stage() clears, so focus moves to Stage first. */
function retry() {
  focusFirstConnected(document.querySelector<HTMLElement>("[data-stage-batch]"));
  void stage();
}

async function stage() {
  const batch = ops.value;
  if (reason.value !== null || !batch?.ok || busy.value) return;
  busy.value = true;
  failure.value = null;
  const missionId = scope.value.mission.id;
  try {
    const result = await stageChange(missionId, {
      summary: batch.summary,
      source: { surface: "add_spacecraft" },
      ops: batch.ops,
    });
    if (result.ok) {
      clearDraft(missionId);
      refreshConfigState(missionId);
      await router.push({
        name: "setup.changes",
        query: { stagedSpacecraft: String(batch.ops.length) },
      });
      return;
    }
    const detail = invalidOpDetails(result.error);
    const row = detail ? ready.value?.report.rows[detail.index] : undefined;
    failure.value = detail
      ? {
          changed: false,
          sentence: `Nothing was staged. ${row?.name ?? `Row ${detail.index + 1}`}: ${detail.errors.map((e) => e.message).join("; ")}`,
        }
      : failureOutcome(result.error, "staged");
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <FailureOutcomeCallout v-if="failure" :outcome="failure">
    Your draft is kept.
    <template #action>
      <ApButton v-if="failure.changed === null" size="compact" :to="{ name: 'setup.changes' }"
        >Staged changes</ApButton
      >
      <ApButton v-else size="compact" @click="retry">Retry</ApButton>
    </template>
  </FailureOutcomeCallout>
  <ApButton
    variant="primary"
    size="commit"
    data-stage-batch
    :disabled="reason !== null || busy"
    :disabled-reason="reason ?? 'Staging…'"
    @click="stage"
    >{{ busy ? "Staging…" : label }}</ApButton
  >
  <p v-if="reason" class="m-0 text-sm text-text-3">{{ reason }}</p>
</template>

<script setup lang="ts">
import { computed, ref } from "vue";
import { spacecraftIdParam, type MissionId, type SpacecraftId } from "@/api/index.ts";
import { useMissionScope } from "@/shell/index.ts";
import { ApCombobox, craftLabel } from "@/ui";
import { useSpacecraftNames } from "./useSpacecraftNames.ts";
import { fetchSpacecraftSearch, type SpacecraftName } from "./api.ts";
import { useSpacecraftSearch } from "./useSpacecraftSearch.ts";

/**
 * The spacecraft pick for any list that grows with the fleet (QA-2506, QA-2511, DEC-TRIAGE-1 ruling
 * 5): `ApCombobox` over the mission's name search, 20 rows at a time ("20 of 312 match"), never the
 * fleet. The chosen craft's label comes from a lookup by id, so an archived craft or one beyond the
 * first rows shows its name and SCID, never a blank or an id. `v-model` is the spacecraft id, or ""
 * for none.
 */
const props = defineProps<{
  label: string;
  hint?: string | undefined;
  error?: string | null | undefined;
  required?: boolean | undefined;
  disabled?: boolean | undefined;
  hiddenLabel?: boolean | undefined;
  size?: "compact" | "standard" | undefined;
  mono?: boolean | undefined;
  clearable?: boolean | undefined;
  placeholder?: string | undefined;
  /** Ids that cannot be picked again (already chosen), each shown with `disabledReason`. */
  disabledIds?: ReadonlySet<string> | undefined;
  disabledReason?: string | undefined;
  /** The mission to search; a screen inside a mission leaves it out and gets the console's. */
  missionId?: MissionId | undefined;
  /** Another search read with the same shape (a dashboard's scope search); default: the mission's names. */
  fetcher?: typeof fetchSpacecraftSearch | undefined;
}>();
const model = defineModel<string>({ required: true });
const emit = defineEmits<{
  /** The person picked (or cleared) a craft: its name and SCID, or null when cleared. */
  chosen: [spacecraft: SpacecraftName | null];
}>();

const scope = props.missionId === undefined ? useMissionScope() : null;
const missionId = computed<MissionId | null>(
  () => props.missionId ?? scope?.value.mission.id ?? null,
);
const text = ref("");
const search = useSpacecraftSearch(missionId, text, props.fetcher ?? fetchSpacecraftSearch);
const chosenId = computed<SpacecraftId | null>(() =>
  model.value === "" ? null : spacecraftIdParam(model.value),
);
const names = useSpacecraftNames(missionId, () =>
  chosenId.value === null ? [] : [chosenId.value],
);
const chosenLabel = computed(() => {
  const found = chosenId.value === null ? null : names.nameOf(chosenId.value);
  return found === null ? undefined : craftLabel(found);
});
function onPick(value: string) {
  model.value = value;
  emit("chosen", search.rows.value.find((row) => row.id === value) ?? null);
}
const options = computed(() =>
  search.options.value.map((option) =>
    props.disabledIds?.has(option.value)
      ? { ...option, disabled: props.disabledReason ?? "Already chosen" }
      : option,
  ),
);
</script>

<template>
  <ApCombobox
    :model-value="model"
    :label="label"
    :options="options"
    :selected-label="chosenLabel"
    :matched="search.matched.value"
    :status="search.status.value"
    noun="spacecraft"
    :hint="hint"
    :error="error"
    :required="required"
    :disabled="disabled"
    :hidden-label="hiddenLabel"
    :size="size"
    :mono="mono"
    :clearable="clearable"
    :placeholder="placeholder ?? 'Search by name or SCID'"
    @update:model-value="onPick"
    @search="(q) => (text = q)"
    @retry="search.retry"
  />
</template>

<script setup lang="ts">
import { computed, ref, useId } from "vue";
import { RouterLink } from "vue-router";
import {
  formatCount,
  plural,
  ApButton,
  ApCallout,
  ApChip,
  ApPanel,
  ApRemote,
  ApSelect,
  planeWord,
} from "@/ui";
import {
  FleetMatrix,
  SpacecraftPicker,
  fleetStates,
  fleetStateWord,
  type FleetLayout,
  type FleetSpacecraft,
} from "@/features/fleet/index.ts";
import type { RemoteState } from "@/api/index.ts";
import OmittedNote from "@/api/OmittedNote.vue";
import { firstOfText } from "@/api/omittedText.ts";
import { chipWords, leftQueryWords, type TargetQuery } from "./targets.ts";

/** C1 · Targets by live query (R02); identity on every line (R01). */
const props = defineProps<{
  query: TargetQuery;
  targets: readonly FleetSpacecraft[];
  /** Spacecraft that were targets under this query and no longer match it. */
  left: readonly FleetSpacecraft[];
  /** More spacecraft match the chips than one request may name (2,000). */
  truncated: boolean;
  planes: readonly number[];
  profiles: readonly Readonly<{ id: string; name: string }>[];
  /** A target's row (name, SCID), or null while it is read. */
  rowOf: (id: string) => FleetSpacecraft | null;
  /** U51: each target's catalog revision, only when the targets span more than one. */
  revisions?: ReadonlyMap<string, string> | null | undefined;
  /** The target matrix: the compact layout of the fleet and the ids the query names (R66). */
  matrix: Readonly<{ layout: RemoteState<FleetLayout>; ids: ReadonlySet<string> }>;
}>();
const emit = defineEmits<{
  change: [query: TargetQuery];
  drop: [];
  /** The matrix was opened: read the layout. */
  matrix: [];
  retryMatrix: [];
}>();
const set = (patch: Partial<TargetQuery>) => emit("change", { ...props.query, ...patch });

const keepLeft = () =>
  set({ explicit: [...props.query.explicit, ...props.left.map((sc) => sc.id)] });

/**
 * The target matrix (R66): one cell per spacecraft over the layout, filled where the query names it.
 * A click adds the spacecraft as an explicit target, or removes it when it was added that way; a
 * plane's label picks the plane chip, which the server resolves to ids like the Plane select.
 * Explicit ids are what the approver sees (DEC-ORCH-14).
 */
function toggle(id: string) {
  set({
    explicit: explicit.value.has(id)
      ? props.query.explicit.filter((x) => x !== id)
      : [...props.query.explicit, id],
  });
}
const onMatrixToggle = (e: Event) => {
  if (e.target instanceof HTMLDetailsElement && e.target.open) emit("matrix");
};

/**
 * The target list (lead, scale 11-15): rendered only while its <details> is open, and capped at
 * LIST_CAP rows until 'Show all', so 1,000 targets don't cost 6,000 nodes on every Compose mount.
 */
const LIST_CAP = 200;
const listOpen = ref(false);
const showAll = ref(false);
/**
 * a11y B3 (#243): Show all N ↔ Show first N stays put with aria-expanded (it used to unmount on
 * click); the BatchPreview pair, since it goes back to the first rows (ca-ux).
 */
const listId = useId();
const onToggle = (e: Event) => {
  if (e.target instanceof HTMLDetailsElement) listOpen.value = e.target.open;
};
const listed = computed(() => (showAll.value ? props.targets : props.targets.slice(0, LIST_CAP)));

const planeModel = computed({
  get: () => (props.query.plane === null ? "" : String(props.query.plane)),
  set: (v: string) => set({ plane: v === "" ? null : Number(v) }),
});
const profileModel = computed({
  get: () => props.query.profile ?? "",
  set: (v: string) => set({ profile: v || null }),
});
const stateModel = computed({
  get: () => props.query.states[0] ?? "",
  set: (v: string) => set({ states: fleetStates.filter((s) => s === v) }),
});
const words = computed(() =>
  chipWords(props.query, (id) => props.profiles.find((p) => p.id === id)?.name ?? id),
);
const explicit = computed(() => new Set(props.query.explicit));
/** The keyboard path to one craft: a search, never the fleet's list. */
function addOne(id: string) {
  if (id && !explicit.value.has(id)) set({ explicit: [...props.query.explicit, id] });
}
</script>

<template>
  <ApPanel index="C1" title="Targets · live query" :meta="plural(targets.length, 'target')" flush>
    <div class="flex flex-col gap-3 p-4">
      <ApCallout v-if="truncated" tone="caution" role="alert">
        More than 2,000 spacecraft match these chips. Narrow the query: a request can't name them
        all.
      </ApCallout>
      <ApCallout v-if="left.length" tone="caution">
        {{ leftQueryWords(left) }}
        <template #action>
          <span class="flex gap-1">
            <ApButton size="compact" @click="keepLeft">Keep</ApButton>
            <ApButton size="compact" variant="ghost" @click="emit('drop')">Drop</ApButton>
          </span>
        </template>
      </ApCallout>
      <div class="flex flex-wrap items-end gap-2">
        <ApSelect
          v-model="planeModel"
          label="Plane"
          size="compact"
          :hint="firstOfText(planes, 'planes')"
          :options="[
            { value: '', label: 'Any plane' },
            ...planes.map((p) => ({
              value: String(p),
              label: planeWord(p),
            })),
          ]"
        />
        <ApSelect
          v-model="profileModel"
          label="Profile"
          size="compact"
          :options="[
            { value: '', label: 'Any profile' },
            ...profiles.map((p) => ({ value: p.id, label: p.name })),
          ]"
        />
        <ApSelect
          v-model="stateModel"
          label="State"
          size="compact"
          :options="[
            { value: '', label: 'Any state' },
            ...fleetStates.map((s) => ({ value: s, label: fleetStateWord(s) })),
          ]"
        />
        <SpacecraftPicker
          model-value=""
          label="Add spacecraft"
          size="compact"
          placeholder="Name or SCID"
          :disabled-ids="explicit"
          disabled-reason="Already a target"
          @update:model-value="addOne"
        />
      </div>
      <div v-if="words.length || query.explicit.length" class="flex flex-wrap gap-1.5">
        <ApChip v-for="w in words" :key="w">{{ w }}</ApChip>
        <ApChip
          v-for="id in query.explicit"
          :key="id"
          removable
          :remove-label="`Remove ${rowOf(id)?.name ?? 'spacecraft'}`"
          @remove="set({ explicit: query.explicit.filter((x) => x !== id) })"
          >{{ rowOf(id)?.name ?? "Loading…" }}</ApChip
        >
      </div>
      <details @toggle="onMatrixToggle">
        <summary class="ap-label cursor-pointer">
          Fleet matrix · click a cell to add or remove
        </summary>
        <div class="pt-2">
          <ApRemote
            :state="matrix.layout"
            loading-label="LOADING MATRIX…"
            @retry="emit('retryMatrix')"
          >
            <template #default="{ value: layout }">
              <OmittedNote :list="layout.rows" noun="spacecraft" />
              <FleetMatrix
                mode="selection"
                :spacecraft="layout.rows"
                :selected-plane="query.plane"
                :matches="(sc) => matrix.ids.has(sc.id)"
                no-plane-picker
                @open="(sc) => toggle(sc.id)"
                @select-plane="(plane) => set({ plane })"
              />
            </template>
          </ApRemote>
        </div>
      </details>
      <details v-if="targets.length" @toggle="onToggle">
        <summary class="ap-label cursor-pointer">
          Show {{ plural(targets.length, "target") }}
        </summary>
        <ul v-if="listOpen" :id="listId" class="m-0 max-h-48 list-none overflow-auto p-0 pt-2">
          <li v-for="sc in listed" :key="sc.id" class="flex gap-3 py-0.5 font-mono text-sm">
            <RouterLink
              :to="{ name: 'ops.spacecraft', params: { scId: sc.scid } }"
              class="text-readout no-underline hover:underline"
              >{{ sc.name }}</RouterLink
            >
            <span class="text-text-3">SCID {{ sc.scid }}</span>
            <span class="text-text-3">{{ sc.profile?.name ?? "no profile" }}</span>
            <span v-if="revisions?.get(sc.id)" class="text-text-4">{{ revisions.get(sc.id) }}</span>
          </li>
          <li v-if="targets.length > LIST_CAP" class="pt-1">
            <ApButton
              size="compact"
              variant="ghost"
              :aria-expanded="showAll"
              :aria-controls="listId"
              @click="showAll = !showAll"
              >{{
                showAll
                  ? `Show first ${formatCount(LIST_CAP)}`
                  : `Show all ${formatCount(targets.length)}`
              }}</ApButton
            >
          </li>
        </ul>
      </details>
    </div>
  </ApPanel>
</template>

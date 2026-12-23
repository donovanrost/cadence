<script setup lang="ts">
import { usePagedQuery, type MissionId } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live";
import { computed, ref } from "vue";
import {
  ApButton,
  ApCallout,
  ApEmptyState,
  ApPanel,
  ApRemote,
  PagedMore,
  useInPlaceSwap,
} from "@/ui";
import OverrideCreate from "./OverrideCreate.vue";
import ExtraRoutesList from "./ExtraRoutesList.vue";
import OverridesList from "./OverridesList.vue";
import { fetchOverridesPage, type OverridesKey, type ProfileDetail } from "./api.ts";

/**
 * P3 Overrides: the spacecraft that differ from the profile, Reset, and Add override. Catalog and
 * framing overrides don't depend on the routing model (qa #65); only routing overrides wait for it.
 */
const props = defineProps<{ missionId: MissionId; detail: ProfileDetail; canStage: boolean }>();
/** R95: the overrides come a page at a time (a profile holds up to one per craft). */
const key = computed<OverridesKey>(() => ({
  missionId: props.missionId,
  profileId: props.detail.profile.id,
  spacecraftId: null,
}));
const pages = usePagedQuery(key, fetchOverridesPage, (o) => `${o.spacecraft.id}:${o.path}`);
useMissionInvalidation(
  computed(() => props.missionId),
  ["spacecraft", "configuration"],
  pages.refetch,
);
/** U79: the spacecraft's own extra routes are overrides too (shown, not added, here). */
const extraRoutes = computed(() => props.detail.extra_routes ?? []);
// a11y A1/A5: Add override swaps in the form above the panel; focus its first field, and on Cancel
// return to Add override. (B1: focus moves into the form, so Tab runs on from there.)
const root = ref<HTMLElement | null>(null);
const add = useInPlaceSwap(root);
const adding = add.open;
</script>

<template>
  <div ref="root" class="contents">
    <OverrideCreate
      v-if="adding"
      data-swap-editor
      :mission-id="missionId"
      :detail="detail"
      @cancel="add.hide()"
    />
    <ApPanel
      index="P3"
      title="Overrides"
      :meta="`${detail.override_count} of ${detail.inherit_count} differ`"
      flush
    >
      <template v-if="canStage && !adding" #header>
        <ApButton size="compact" data-swap-opener @click="add.show">Add override</ApButton>
      </template>
      <ApCallout v-if="detail.routing_model === 'per_spacecraft'" tone="info">
        This profile's spacecraft set their own routing, so routing isn't overridden here. Catalog
        and framing overrides work.
      </ApCallout>
      <ApRemote
        :state="pages.state.value"
        loading-label="Loading the overrides…"
        @retry="pages.refetch"
      >
        <template #default="{ value: page }">
          <ApEmptyState
            v-if="page.items.length === 0 && extraRoutes.length === 0"
            state="off"
            :headline="`All ${detail.inherit_count} spacecraft match the profile`"
          />
          <template v-if="page.items.length > 0">
            <OverridesList
              :mission-id="missionId"
              :overrides="page.items"
              :fields="detail.sections.flatMap((s) => s.fields)"
              :can-stage="canStage"
            />
            <PagedMore
              class="border-t border-hairline px-4 py-2.5"
              :query="pages"
              :shown="page.items.length"
              :total="page.meta.total"
              noun="overrides"
              :has-more="page.next !== null"
              end-reason="Every override is shown"
            />
          </template>
        </template>
      </ApRemote>
      <ExtraRoutesList v-if="extraRoutes.length > 0" :routes="extraRoutes" />
    </ApPanel>
  </div>
</template>

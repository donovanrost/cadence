<script setup lang="ts">
import { computed } from "vue";
import { useRouter, type RouteLocationRaw } from "vue-router";
import {
  formatCountdown,
  useNow,
  ApBreadcrumb,
  ApButton,
  ApFact,
  ApPageHeader,
  ApStatStrip,
  ApTabLinks,
  ApTag,
  type ApCrumb,
  type ApTabLink,
  type OpState,
  planeWord,
  planeSlotLabel,
} from "@/ui";
import type { Scid } from "@/api/index.ts";
import { spacecraftTabs, type SpacecraftTab } from "@/shell";
import { useCommandAccess } from "@/features/commands/index.ts";
import type { FleetNeighbour, FleetSpacecraft } from "@/features/fleet/index.ts";
import { usePrevNextKeys } from "./usePrevNextKeys.ts";

/**
 * Shared spacecraft header (Investigate spec): breadcrumb, title + state, actions, facts, tabs.
 * With `sc` null (the row read has not landed, QA-MS301) it renders the same structure from the
 * route's SCID alone, so the tab below it does not shift when the row arrives.
 */
const props = defineProps<{
  sc: FleetSpacecraft | null;
  scid: Scid;
  /** Worst active state (alarm first), from the alarms read; null while there is no row. */
  hero: { state: OpState; label: string } | null;
  prev: FleetNeighbour | null;
  next: FleetNeighbour | null;
  tab: SpacecraftTab;
}>();
const router = useRouter();
/** Members without command access get no Command button (DECISIONS #38). */
const access = useCommandAccess();
const now = useNow();

const at = (sc: FleetNeighbour): RouteLocationRaw => ({
  name: "ops.spacecraft",
  params: { scId: sc.scid, tab: props.tab },
});
usePrevNextKeys(
  () => (props.prev ? at(props.prev) : null),
  () => (props.next ? at(props.next) : null),
  router,
);

const crumbs = computed((): readonly ApCrumb[] => {
  const sc = props.sc;
  if (sc === null) return [{ label: "Fleet", to: { name: "ops.fleet" } }];
  const plane: readonly ApCrumb[] =
    sc.plane === null
      ? []
      : [
          {
            label: planeWord(sc.plane),
            to: { name: "ops.fleet", query: { plane: String(sc.plane) } },
          },
        ];
  return [{ label: "Fleet", to: { name: "ops.fleet" } }, ...plane, { label: sc.name }];
});

const facts = computed(() => {
  const sc = props.sc;
  const list: { label: string; value: string; next?: boolean }[] = [
    { label: "SCID", value: String(props.scid) },
  ];
  if (sc === null) return list;
  if (sc.profile?.name)
    list.push({
      label: "Profile",
      value: `${sc.profile.name}${sc.profile.version === null ? "" : ` · v${sc.profile.version}`}`,
    });
  if (sc.plane !== null)
    list.push({
      label: "Orbit",
      value: planeSlotLabel(sc) ?? "",
    });
  if (sc.last_received_at)
    list.push({
      label: "Last TLM",
      value: formatCountdown(new Date(sc.last_received_at), now.value),
    });
  if (sc.last_los_at)
    list.push({ label: "Last LOS", value: formatCountdown(new Date(sc.last_los_at), now.value) });
  if (sc.next_aos_at)
    list.push({
      label: "Next AOS",
      value: formatCountdown(new Date(sc.next_aos_at), now.value),
      next: true,
    });
  return list;
});

const tabs = computed((): readonly ApTabLink[] =>
  spacecraftTabs.map((key) => ({
    key,
    label: key[0]?.toUpperCase() + key.slice(1),
    to: { name: "ops.spacecraft", params: { scId: props.scid, tab: key } },
  })),
);
const title = computed(() => props.sc?.name ?? `SCID ${String(props.scid)}`);
const place = computed(() => (props.sc?.plane == null ? "the fleet" : "its plane"));
/** The Command link needs the row's id; until it lands the button holds its place, disabled. */
const commandTo = computed((): RouteLocationRaw | undefined =>
  props.sc === null
    ? undefined
    : { name: "ops.commands.new", query: { targets: `sc:${props.sc.id}` } },
);
</script>

<template>
  <div class="flex flex-none flex-col gap-2.5">
    <div class="flex items-center justify-between gap-3">
      <ApBreadcrumb :crumbs="crumbs" />
      <!-- The SCID digits are kept, invisible, when a neighbour is missing or not read yet, so the
           buttons keep their width when the row lands (QA-MS301). -->
      <div class="flex gap-1.5">
        <ApButton
          size="compact"
          variant="ghost"
          :to="prev ? at(prev) : undefined"
          :disabled="!prev"
          :disabled-reason="`First in ${place}`"
          :aria-label="
            prev ? `${prev.scid}, previous spacecraft ${prev.name}` : 'Previous spacecraft'
          "
          ><span aria-hidden="true">[</span>
          <span :class="{ invisible: !prev }">{{ prev?.scid ?? scid }}</span></ApButton
        >
        <ApButton
          size="compact"
          variant="ghost"
          :to="next ? at(next) : undefined"
          :disabled="!next"
          :disabled-reason="`Last in ${place}`"
          :aria-label="next ? `${next.scid}, next spacecraft ${next.name}` : 'Next spacecraft'"
          ><span :class="{ invisible: !next }">{{ next?.scid ?? scid }}</span>
          <span aria-hidden="true">]</span></ApButton
        >
      </div>
    </div>
    <ApPageHeader :title="title">
      <template #status>
        <ApTag v-if="hero" :state="hero.state" :label="hero.label" />
        <!-- Holds the tag's place while the row is read. -->
        <span v-else class="inline-block h-5 w-20" aria-hidden="true" />
      </template>
      <ApButton
        v-if="access.request"
        size="compact"
        :to="commandTo"
        :disabled="commandTo === undefined"
        disabled-reason="Loading the spacecraft"
        >Command</ApButton
      >
    </ApPageHeader>
    <ApStatStrip :columns="facts.length" label="Spacecraft facts">
      <ApFact
        v-for="fact in facts"
        :key="fact.label"
        :label="fact.label"
        :value="fact.value"
        :next="fact.next ?? false"
      >
        <!-- One line however long the value: a wrapped profile name would grow the strip when the
             row lands and shift the tab (QA-MS301). The full text stays in the tooltip. -->
        <span class="block truncate" :title="fact.value">{{ fact.value }}</span>
      </ApFact>
    </ApStatStrip>
    <ApTabLinks :links="tabs" :active="tab" label="Spacecraft sections" />
  </div>
</template>

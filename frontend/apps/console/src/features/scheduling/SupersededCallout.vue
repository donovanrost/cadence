<script setup lang="ts">
import { computed } from "vue";
import { ApCallout, formatAbsolute } from "@/ui";
import { decoders, isKnown } from "@/api";
import type { Superseded } from "./api/index.ts";

type SupersededReason = Exclude<Superseded["reason"], Readonly<{ unrecognized: string }>>;

/**
 * Why this draft is no longer current (ux: superseded state): what changed, when, by whom. `role`
 * is "alert" when the person's own Submit was just refused because of it (#654, B6); else polite.
 */
const props = defineProps<{ superseded: Superseded; role?: "alert" | undefined }>();
const REASONS: Readonly<Record<SupersededReason, string>> = {
  template_changed: "A contact rule template changed",
  requirement_changed: "A contact rule changed",
  requirement_closed: "A contact rule was closed",
};
const sentence = computed(() => {
  const s = props.superseded;
  const who = s.by?.name ? ` by ${s.by.name}` : "";
  // An unknown reason still says the rules changed (the server's own word isn't a sentence).
  const why = isKnown(s.reason) ? REASONS[s.reason] : "The contact rules changed";
  return `${why}${who} at ${formatAbsolute(new Date(s.at))}, so this draft no longer matches the current rules. Nothing was submitted.`;
});
const changes = computed(() =>
  props.superseded.changes.map((c) => {
    const what = `${c.kind === "template" ? "Template" : "Rule"} ${c.name ?? c.id}`;
    const versions =
      c.from_version !== null && c.to_version !== null
        ? ` v${c.from_version} → v${c.to_version}`
        : "";
    return `${what}${versions}`;
  }),
);
/** The changes the server sent past the cut (QA-2416): the line names how many more there are. */
const moreChanges = computed(() => decoders.omittedOf(props.superseded.changes));
</script>

<template>
  <ApCallout tone="stale" :role="role">
    <span class="flex flex-col gap-1">
      <span>{{ sentence }}</span>
      <span v-for="line in changes" :key="line" class="font-mono text-sm text-text-2">{{
        line
      }}</span>
      <span v-if="moreChanges > 0" class="font-mono text-sm text-text-2"
        >and {{ moreChanges }} more changes</span
      >
    </span>
  </ApCallout>
</template>

<script setup lang="ts">
import type { Unshown } from "@/api";
import { UnshownCallout } from "@/features/now/index.ts";
import { ApCallout, ApEmptyState, ApPanel, ApLoadMore, formatAbsolute } from "@/ui";
import AuditTable from "./AuditTable.vue";
import { listWords, sourcePhrase, type AuditEvent, type AuditPage } from "./api.ts";

/** Audit log results: missing-sources note, the table, and Load older (cursor paging). */
const props = defineProps<{
  /** Every page loaded so far, in order. */
  events: readonly AuditEvent[];
  /** The first page's sources (the query's, so the same on every page). */
  sources: AuditPage["sources"];
  /** When the server last built the log; null while the first build has not ended (R88). */
  builtAt: string | null;
  /** U86: the events every loaded page left out, for the line above the table. */
  unshown: readonly Unshown[];
  hasMore: boolean;
  loading: boolean;
  failed: boolean;
  span: string;
}>();
defineEmits<{ older: [] }>();
const words = (which: "included" | "missing") => listWords(props.sources[which].map(sourcePhrase));
const capitalized = (text: string) => text.charAt(0).toUpperCase() + text.slice(1);
</script>

<template>
  <ApCallout v-if="builtAt === null" tone="info">
    The audit log is being built. Events appear when the first build ends; reload in a moment.
  </ApCallout>
  <ApCallout v-if="sources.missing.length > 0" tone="info">
    Showing {{ words("included") }}. {{ capitalized(words("missing")) }} aren't in the audit log
    yet.
  </ApCallout>
  <ApPanel index="L1" title="Audit" flush>
    <p v-if="builtAt !== null" class="m-0 px-4 pt-2 text-xs text-secondary">
      As of {{ formatAbsolute(builtAt) }}. Actions of the last few seconds can be missing.
    </p>
    <UnshownCallout :unshown="unshown" noun="event" />
    <ApEmptyState
      v-if="events.length === 0 && unshown.length === 0 && builtAt !== null"
      :headline="`No audited actions in the last ${span}`"
    />
    <AuditTable v-else-if="events.length > 0" :events="events">
      <template #footer>
        <ApLoadMore
          v-if="hasMore || failed || events.length > 0"
          class="border-t border-hairline px-4 py-2.5"
          :shown="events.length"
          noun="events"
          label="Load older"
          :has-more="hasMore"
          :busy="loading"
          :error="failed ? '' : null"
          end-reason="No older events"
          @more="$emit('older')"
        />
      </template>
    </AuditTable>
  </ApPanel>
</template>

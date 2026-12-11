<script setup lang="ts">
import { ApLoadMore } from "@cadence/apogee-ui";
import { describeApiError } from "./http.ts";
import type { PagedQuery } from "./use-paged-query.ts";

/**
 * The Load more footer of a `usePagedQuery` list: binds `ApLoadMore` to the query's busy and
 * failure state (the kit takes plain props). `load` replaces the query's `more` where the screen
 * moves focus to the first new row once it lands.
 */
const props = defineProps<{
  query: Pick<PagedQuery<unknown, unknown>, "more" | "moreBusy" | "moreError">;
  shown?: number | undefined;
  hasMore: boolean;
  total?: number | null | undefined;
  noun?: string | undefined;
  note?: string | undefined;
  label?: string | undefined;
  endReason?: string | undefined;
  load?: (() => unknown) | undefined;
  /** A filter change's first page is on its way (`pending`): Load more waits too. */
  waiting?: boolean | undefined;
}>();
</script>

<template>
  <ApLoadMore
    :shown="shown"
    :total="total"
    :noun="noun"
    :note="note"
    :label="label"
    :end-reason="endReason"
    :has-more="hasMore"
    :busy="query.moreBusy.value || waiting === true"
    :error="query.moreError.value ? describeApiError(query.moreError.value) : null"
    @more="load ? load() : props.query.more()"
  />
</template>

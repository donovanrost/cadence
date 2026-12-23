import { computed, type Ref } from "vue";
import type { OrganizationId } from "@/api/ids.ts";
import { coalesce } from "./coalesce.ts";
import { defaultThrottleMs } from "./mission.ts";
import { invalidateHint } from "./invalidateHint.ts";
import { useChannelEvent } from "./useChannelEvent.ts";

/** What an `organization:<id>` channel invalidates (realtime.md). */
export const organizationResources = [
  // R108c: a build of the organization's audit log ended, so its entries moved.
  "audit",
] as const;
export type OrganizationResource = (typeof organizationResources)[number];

/**
 * Calls `refetch` when the server invalidates any of `resources` for the organization, and after
 * a socket reconnect. The organization-level twin of `useMissionInvalidation`: null pauses, the
 * first invalidation refetches at once, the rest of a `throttleMs` window (default 2 s) refetch
 * once at its end.
 */
export function useOrganizationInvalidation(
  organizationId: Readonly<Ref<OrganizationId | null>>,
  resources: readonly OrganizationResource[],
  refetch: () => void,
  options: Readonly<{ throttleMs?: number }> = {},
) {
  const wanted = new Set<string>(resources);
  const topic = computed(() =>
    organizationId.value ? `organization:${organizationId.value}` : null,
  );
  const run = coalesce(refetch, options.throttleMs ?? defaultThrottleMs);
  useChannelEvent(topic, "invalidate", invalidateHint, {
    onEvent: (payload) => {
      if (payload.resources.some((resource) => wanted.has(resource))) run.call();
    },
    onResync: run.flush,
  });
}

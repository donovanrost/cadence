import { array, object, optional, token, type Decoded } from "@/api/decode.ts";

/** The most ids a scope names; the server leaves a resource unscoped past this (realtime.md). */
export const maxScopeIds = 50;

/**
 * The `invalidate` push of a mission channel (realtime.md): the resources that changed, and for
 * `telemetry` and `commanding` which spacecraft or command groups the changes were about. A
 * resource with no entry in `scopes` is unscoped: refetch everything that depends on it.
 * Unknown resource names are tolerated so the server can add areas without breaking clients.
 */
export const invalidateHint = object({
  // bound: the resource names pending in one window, a closed set of area names (apps/cadence_web/lib/cadence_web/console/workspace/invalidation_hints.ex:42-50)
  resources: array(token, 64),
  scopes: optional(
    object({
      // bound: `@max_ids 50`, past it the server sends no scope (apps/cadence_web/lib/cadence_web/console/workspace/invalidation_hints.ex:12,53)
      telemetry: optional(object({ spacecraft_ids: array(token, maxScopeIds) })),
      // bound: `@max_ids 50`, past it the server sends no scope (apps/cadence_web/lib/cadence_web/console/workspace/invalidation_hints.ex:12,53)
      commanding: optional(object({ command_group_ids: array(token, maxScopeIds) })),
    }),
  ),
});

export type InvalidateHint = Decoded<typeof invalidateHint>;

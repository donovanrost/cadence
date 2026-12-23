import {
  decoders as d,
  type Decoded,
  type MissionId,
  type ApiResult,
  request,
} from "@/api/index.ts";
import { unavailableSources } from "@/features/now/unavailable.ts";
import { sessionReader } from "@/api/session.ts";

/** Contract: docs/apogee/api/ops.md, `GET /missions/:id/counts`. A null count means "can't compute". */
export const countsReader = d.object({
  observed_at: d.timestamp,
  alarms: d.nullable(
    d.object({
      active: d.integer,
      critical: d.integer,
      caution: d.integer,
      unacknowledged: d.integer,
      limits_configured: d.boolean,
    }),
  ),
  commands: d.nullable(d.object({ open: d.integer, awaiting_viewer: d.integer })),
  fleet: d.nullable(d.object({ total: d.integer })),
  contacts: d.nullable(d.object({ in_contact: d.integer })),
  // U31 (3d891b4b): open "needs acknowledgment" items, for the mobile Now badge. Optional so an
  // older server's /counts still decodes.
  attention: d.optional(
    d.nullable(
      d.object({
        open: d.integer,
        acknowledged: d.integer,
        /** Sources that could not be counted: the totals are partial while there are any. */
        degraded: d.optional(unavailableSources),
      }),
    ),
  ),
  /**
   * U38: whether the mission runtime applied the active configuration (domain
   * MissionRuntimeStatus, same source and 60 s debounce as the mission_runtime attention item).
   * Optional until api-ops ships it; null = nothing to say.
   */
  runtime: d.optional(
    d.nullable(
      d.object({
        // An unknown state reads as nothing to say (U38); an unknown reason gets no fix line.
        state: d.known(["applied", "not_applied"]),
        reason: d.optional(
          d.nullable(
            d.known(["spec_mismatch", "reconcile_crashed", "runtime_not_running", "apply_failed"]),
          ),
        ),
        desired_generation: d.optional(d.nullable(d.integer)),
        applied_generation: d.optional(d.nullable(d.integer)),
        /** When the reconciler first failed for the desired generation. */
        since: d.optional(d.nullable(d.timestamp)),
        /** When it last applied a generation (the "resumed at" time). */
        applied_at: d.optional(d.nullable(d.timestamp)),
        /** When the desired generation was activated (asked of domain). */
        activated_at: d.optional(d.nullable(d.timestamp)),
      }),
    ),
  ),
  /**
   * The top bar's fleet posture (api-ops 64b16a90e; ux IA §Top bar): the same numbers and rule as
   * GET /fleet's counts, without the rows. Optional so an older server's /counts still decodes
   * (the posture then shows nothing, U20); null only if the read failed.
   */
  posture: d.optional(
    d.nullable(
      d.object({
        critical: d.integer,
        caution: d.integer,
        stale: d.integer,
        nominal: d.integer,
        never_heard: d.integer,
        total: d.integer,
        limits_configured: d.boolean,
        /** degraded: the history store didn't answer, so stale and never-heard can't be told apart. */
        telemetry: d.known(["ok", "degraded"]),
        observed_at: d.timestamp,
      }),
    ),
  ),
});

export type OpsCounts = Decoded<typeof countsReader>;

export function fetchCounts(
  missionId: MissionId,
  signal: AbortSignal,
): Promise<ApiResult<OpsCounts>> {
  return request(`/missions/${encodeURIComponent(missionId)}/counts`, countsReader, { signal });
}

const enterReader = d.object({ expires_at: d.timestamp });
const emptyReader = (value: unknown) => value;

/** POST /session/admin-mode: the password step-up; the reply carries the expiry. */
export function postAdminMode(password: string) {
  return request("/session/admin-mode", enterReader, { method: "POST", body: { password } });
}

/** DELETE /session/admin-mode: leaving is immediate and idempotent (204). */
export function deleteAdminMode() {
  return request("/session/admin-mode", emptyReader, { method: "DELETE" });
}

/** PUT /session/organization: select the organization a platform admin's URL names. */
export function selectOrganization(slug: string) {
  return request("/session/organization", sessionReader, {
    method: "PUT",
    body: { organization_slug: slug },
  });
}

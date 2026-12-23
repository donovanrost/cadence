import type { MissionId } from "@/api/index.ts";
import { actor, decisionRecordFields, decoders as d, orNull, request, type Decoded } from "@/api";
import { configurationChangesField, craftRef } from "./configurationChanges.ts";

/**
 * L10 app activation approvals (api activations.md, be59d4f32): a save that needs
 * activation waits for a second person; approving applies it at once.
 */
const base = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/activations`;

/** U41: why an approved activation didn't apply. */
export const applyCodes = [
  "activation_execution_interrupted",
  "spacecraft_configuration_review_stale",
  "approved_activation_content_mismatch",
  // U88 (domain, 11-18): not retryable; a new request is the only way on.
  "mission_model_revision_not_in_catalog",
] as const;

export const requestStates = [
  "approval_pending",
  "approved",
  "rejected",
  "withdrawn",
  "superseded",
] as const;
const row = d.object({
  id: d.token,
  // knownText: a new kind still renders its server summary (fe-ops, Now).
  // null: any other mission activation (api activations.md).
  kind: d.nullable(d.knownText(["spacecraft_configuration"] as const)),
  // free-text: the server's sentence for what the request activates.
  summary: d.string,
  binding_set: d.object({ id: d.token, version: d.integer }),
  requested_by: orNull(actor),
  requested_at: d.timestamp,
  state: d.known(requestStates),
  decision: d.nullable(
    d.object({
      /** P3 (#227): `not_required` when the mission's setting needed no second person. */
      state: d.known(["approved", "rejected", "withdrawn", "not_required"] as const),
      by: orNull(actor),
      at: d.timestamp,
      // free-text: the reason the reviewer gave; an approve's comment is optional (P3 ruling 3).
      reason: orNull(d.string),
      /** P3 (#227): what a born-approved request came from (a change-set review, a workspace). */
      source: d.optional(
        d.nullable(
          d.object({
            // api 11-18: (B)'s workspace sends spacecraft_configuration; read any other kind as text.
            kind: d.knownText(["change_set_review", "spacecraft_configuration"] as const),
            id: d.token,
          }),
        ),
      ),
      ...decisionRecordFields,
    }),
  ),
  execution: d.nullable(
    d.object({
      state: d.known(["in_progress", "succeeded", "failed"] as const),
      /** Resume addition (plans/activations.md): when it failed or stalled, and why by code. */
      since: d.optional(d.nullable(d.timestamp)),
      /** #227 (ux U89, 11-18): when a succeeded apply finished; absent until api sends it. */
      finished_at: d.optional(d.nullable(d.timestamp)),
      error_code: d.optional(d.nullable(d.known(applyCodes))),
      /** U41 (domain 8f30aac21): whether Retry apply can succeed; absent reads as no. */
      retryable: d.optional(d.boolean),
      // free-text: domain's U41 sentence for a known code; never shown for an unknown one (U20).
      error: d.nullable(d.string),
    }),
  ),
  can_decide: d.boolean,
  /** domain L10 asks (11-13): the newer request that replaced this one; absent until api sends it. */
  superseded_by: d.optional(d.nullable(d.token)),
  superseded_at: d.optional(d.nullable(d.timestamp)),
});
export type ActivationRequest = Decoded<typeof row>;

const listReader = d.object({
  // bound: a page of @page 25, newest first (apps/cadence_fleet/lib/cadence/fleet/activations/directory.ex:17,28)
  requests: d.array(row, 500),
  next: d.nullable(d.string),
  // bound: fixed list: permission words the server grants (the viewer's own), a closed vocabulary
  permissions: d.array(d.known(["activations.approve"] as const), 10),
});
export type ActivationList = Decoded<typeof listReader>;
export type ListKey = Readonly<{ missionId: MissionId; state: "pending" | "decided" }>;
export function fetchActivations(k: ListKey, signal: AbortSignal) {
  return request(`${base(k.missionId)}?state=${k.state}`, listReader, { signal });
}

const detailReader = (value: unknown, path = "") => ({
  ...row(value, path),
  ...d.object({
    // bound: at most four detail rows (apps/cadence_fleet/lib/cadence/fleet/activation_requests/rows.ex:143-156)
    details: d.array(d.object({ label: d.string, value: d.string }), 100),
    comparison: d.nullable(d.object({ report_id: d.token, label: d.string })),
    /** U41 Retry apply is for people who may approve; absent reads as no (asked of api 11-13). */
    // bound: fixed list: permission words the server grants (the viewer's own), a closed vocabulary
    permissions: d.optional(d.array(d.known(["activations.approve"] as const), 10)),
    /** #235: what a spacecraft-configuration request changes (optional until api ships it). */
    ...configurationChangesField,
    /**
     * QA-6403: a configuration request's reviewed craft (Name + SCID, the groups' ref), on every
     * state. The server always sends both keys; they are null for other kinds (and when the review
     * can't be read), so they are required and nullable, never optional.
     */
    // bound: @page 100 (apps/cadence_fleet/lib/cadence/fleet/activation_requests/configuration_changes.ex:28,72)
    spacecraft: d.nullable(d.array(craftRef, 100)),
    spacecraft_total: d.nullable(d.integer),
  })(value, path),
});
export type ActivationDetail = ReturnType<typeof detailReader>;
export type DetailKey = Readonly<{ missionId: MissionId; requestId: string }>;
export function fetchActivation(k: DetailKey, signal: AbortSignal) {
  return request(`${base(k.missionId)}/${encodeURIComponent(k.requestId)}`, detailReader, {
    signal,
  });
}

export type Verb = "approve" | "reject" | "withdraw";
export const decided = d.object({
  request: row,
  outcome: d.optional(d.known(["applied", "needs_review"] as const)),
});
export function decide(k: DetailKey, verb: Verb, reason: string) {
  return request(`${base(k.missionId)}/${encodeURIComponent(k.requestId)}/${verb}`, decided, {
    method: "POST",
    body: { reason },
  });
}

/** Retry apply (resume addition): re-runs a failed or stalled apply; every step is safe to repeat. */
export function resume(k: DetailKey) {
  return request(`${base(k.missionId)}/${encodeURIComponent(k.requestId)}/resume`, decided, {
    method: "POST",
    body: {},
  });
}

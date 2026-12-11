import type { MissionId } from "@/api/index.ts";
import { decoders as d, request } from "@/api";
import {
  grant,
  type Grant,
  grantsReader,
  type GrantBody,
  decided,
  type NarrowChanges,
} from "../grants.ts";

/**
 * L3 automation grants (plans/planning-verbs.md, api agreed 11-13): what lets a service identity
 * plan, repair or submit without a person. Cost stays hidden (DECISIONS #63); the server fills it.
 */
const base = (missionId: MissionId) =>
  `/missions/${encodeURIComponent(missionId)}/contact-planning/grants`;

export function fetchGrants(missionId: MissionId, signal: AbortSignal) {
  return request(base(missionId), grantsReader, { signal });
}

export function issueGrant(missionId: MissionId, body: GrantBody) {
  return request(base(missionId), d.object({ grant }), { method: "POST", body });
}

/** #283: revoke is at once and never refused for a reason or a hash; a reason goes when given. */
export function revokeGrant(missionId: MissionId, g: Grant, reason: string) {
  const why = reason.trim();
  return request(`${base(missionId)}/${encodeURIComponent(g.id)}/revoke`, d.object({ grant }), {
    method: "POST",
    body: why ? { reason: why } : {},
  });
}

const decide = (missionId: MissionId, g: Grant, act: string, body: Record<string, unknown>) =>
  request(`${base(missionId)}/${encodeURIComponent(g.id)}/${act}`, decided, {
    method: "POST",
    body,
  });

/** Approve the proposal as read (its sha256). */
export const approveGrant = (missionId: MissionId, g: Grant, operationId: string) =>
  decide(missionId, g, "approve", { sha256: g.sha256, operation_id: operationId });

export const rejectGrant = (missionId: MissionId, g: Grant, reason: string, operationId: string) =>
  decide(missionId, g, "reject", { reason, operation_id: operationId });

/** #499: resume a suspended grant as read (its sha256); refused like approve. */
export const resumeGrant = (missionId: MissionId, g: Grant, operationId: string) =>
  decide(missionId, g, "resume", { sha256: g.sha256, operation_id: operationId });

export const narrowGrant = (
  missionId: MissionId,
  g: Grant,
  changes: NarrowChanges,
  operationId: string,
) => decide(missionId, g, "narrow", { changes, operation_id: operationId });

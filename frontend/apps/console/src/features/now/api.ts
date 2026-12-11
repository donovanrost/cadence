import type { MissionId } from "@/api/index.ts";
import { decoders as d, request, type ApiResult } from "@/api/index.ts";
import { actionQueueReader, type ActionQueue } from "./actionQueueReader.ts";
import { attentionReader, serverKey, type Attention } from "./attention.ts";

/** GET …/action-queue: the mission's queue, with what couldn't be read left out and described. */
export function fetchActionQueue(
  missionId: MissionId,
  signal?: AbortSignal,
): Promise<ApiResult<ActionQueue>> {
  return request(
    `/missions/${encodeURIComponent(missionId)}/action-queue`,
    actionQueueReader,
    signal ? { signal } : {},
  );
}

/**
 * `GET …/attention/contact_settlement?reservation_id=` (#847): the open settlement item for one
 * pass's booking, or null. Contract: docs/apogee/api/contacts.md.
 */
export function fetchSettlement(
  missionId: MissionId,
  reservationId: string,
  signal?: AbortSignal,
): Promise<ApiResult<Attention | null>> {
  const q = new URLSearchParams({ reservation_id: reservationId });
  return request(
    `/missions/${encodeURIComponent(missionId)}/attention/contact_settlement?${q.toString()}`,
    d.nullable(attentionReader),
    signal ? { signal } : {},
  );
}

/** `/missions/:mission/attention/:source/:id`, the base of every attention-item endpoint. */
export const attentionItemPath = (missionId: MissionId, a: Attention) =>
  `/missions/${encodeURIComponent(missionId)}/attention/${encodeURIComponent(serverKey(a.source))}/${encodeURIComponent(a.id)}`;

/** POST …/acknowledge, with the operator's note when there is one; answers the item. */
export function acknowledgeAttention(
  missionId: MissionId,
  a: Attention,
  note?: string,
): Promise<ApiResult<Attention>> {
  return request(`${attentionItemPath(missionId, a)}/acknowledge`, attentionReader, {
    method: "POST",
    ...(note ? { body: { note } } : {}),
  });
}

/** POST …/resolve with the operator's words as `action_text`; answers the item. */
export function resolveAttention(
  missionId: MissionId,
  a: Attention,
  actionText: string,
): Promise<ApiResult<Attention>> {
  return request(`${attentionItemPath(missionId, a)}/resolve`, attentionReader, {
    method: "POST",
    body: { action_text: actionText },
  });
}

/** 202 {item, run}: only the item is read; the job's own run shows where the job shows. */
const retried = d.object({ item: attentionReader });

/** POST …/retry {confirmed: true, note?}: the job is queued again. */
export async function retryJob(
  missionId: MissionId,
  a: Attention,
  note: string,
): Promise<ApiResult<Attention>> {
  const r = await request(`${attentionItemPath(missionId, a)}/retry`, retried, {
    method: "POST",
    body: { confirmed: true, ...(note ? { note } : {}) },
  });
  return r.ok ? { ok: true, value: r.value.item } : r;
}

/** archive_quarantine's retry answers with counts beside the item (api, U49). */
const archiveRetry = d.object({
  item: attentionReader,
  indexed: d.integer,
  still_failing: d.integer,
});

/**
 * POST …/attention/:source/:id/retry (operate_mission): contact_settlement (#71) answers with the
 * item; archive_quarantine (#88) with {item, indexed, still_failing}, read here down to the item.
 */
export async function retrySettlement(
  missionId: MissionId,
  a: Attention,
): Promise<ApiResult<Attention>> {
  const path = `${attentionItemPath(missionId, a)}/retry`;
  if (a.source !== "archive_quarantine") return request(path, attentionReader, { method: "POST" });
  const r = await request(path, archiveRetry, { method: "POST" });
  return r.ok ? { ok: true, value: r.value.item } : r;
}

/** POST …/contact-plans/:id/execute: start or continue booking (idempotent). */
export function executeContactPlan(
  missionId: MissionId,
  planId: string,
): Promise<ApiResult<{ plan_id: string }>> {
  return request(
    `/missions/${encodeURIComponent(missionId)}/contact-plans/${encodeURIComponent(planId)}/execute`,
    d.object({ plan_id: d.token }),
    { method: "POST", body: {} },
  );
}

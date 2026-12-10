import type { MissionId } from "@/api/index.ts";
import { request, type ApiResult } from "@/api/index.ts";
import { attentionReader, serverKey, type Attention } from "./attention.ts";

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

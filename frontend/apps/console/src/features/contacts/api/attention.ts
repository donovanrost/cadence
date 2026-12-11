import type { MissionId } from "@/api/index.ts";
import { describeApiError, detailsOf, fieldErrors, isError, request } from "@/api/index.ts";
import { short } from "@/features/now/index.ts";
import {
  type ChangeDecision,
  type ChangeOutcome,
  replyReader,
  type ChangeTarget,
} from "../attention.ts";

/**
 * POST …/attention/provider_change/:id/<decision> {reason, proposal_hash} (api 30b3f60b9). The
 * endpoint also finds a flown pass's changes (acknowledge keeps working; api, L14 flown passes).
 */
export async function decideProviderChange(
  missionId: MissionId,
  t: ChangeTarget,
  decision: ChangeDecision,
  reason: string,
): Promise<ChangeOutcome> {
  const path = `/missions/${encodeURIComponent(missionId)}/attention/provider_change/${encodeURIComponent(t.id)}/${decision}`;
  const r = await request(path, replyReader, {
    method: "POST",
    body: { reason, proposal_hash: t.proposalHash },
  });
  if (r.ok) return { status: "done", item: r.value.item };
  const e = r.error;
  const provider = t.provider ?? "The provider";
  if (isError(e, "provider_change_stale")) {
    const item = detailsOf(e, replyReader)?.item ?? null;
    return item
      ? {
          status: "refused",
          text: `${provider} changed it again. Here's the current change.`,
          item,
        }
      : { status: "refused", text: "This change was already decided or replaced.", item: null };
  }
  if (isError(e, "attention_item_not_found"))
    return { status: "refused", text: "This change was already decided or replaced.", item: null };
  // api 84f58b73d / ux U44: past the deadline neither approve nor reject lands.
  if (isError(e, "provider_change_deadline_passed"))
    return {
      status: "refused",
      text: `The deadline passed${t.deadlineAt ? ` at ${short(t.deadlineAt, new Date())}` : ""}. This change stays until ${t.provider ?? "the provider"}'s next update replaces it.`,
      deadlinePassed: true,
    };
  // api (L14 flown passes; ux U44 final): a pending change whose pass has ended.
  if (isError(e, "provider_change_expired"))
    return {
      status: "refused",
      text: "The pass has ended, so this change can't be decided any more.",
      item: null,
    };
  if (e.kind === "forbidden")
    return { status: "refused", text: "Org admins decide provider changes." };
  if (isError(e, "invalid_params")) {
    const f = fieldErrors(e);
    return f.reason
      ? { status: "refused", text: "", reasonError: f.reason }
      : { status: "refused", text: f.proposal_hash ?? describeApiError(e) };
  }
  return {
    status: "unclear",
    text: `It's unclear whether it was recorded (${describeApiError(e)}).`,
  };
}

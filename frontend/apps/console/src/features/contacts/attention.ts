import { formatHourMinute } from "@/ui";
import type { MissionId } from "@/api/index.ts";
import { decoders as d, isError, type ApiError, type ApiResult } from "@/api/index.ts";
import {
  acknowledgeAttention as acknowledgeItem,
  actionText,
  attentionReader,
  resolveAttention as resolveItem,
  type Attention,
} from "@/features/now/index.ts";

/**
 * Contact drawer attention block (ux U32; contacts.md d2632794): the resolution record, what to do
 * per conflict, and Acknowledge / Resolve. Cadence can't act at the provider here, so no copy
 * says it did.
 */

export type AttentionOutcome =
  | { status: "done"; value: Attention }
  | { status: "rejected"; error: ApiError }
  | { status: "unclear"; error: ApiError };

function outcome(result: ApiResult<Attention>): AttentionOutcome {
  if (result.ok) return { status: "done", value: result.value };
  const e = result.error;
  const rejected =
    e.kind === "forbidden" ||
    e.kind === "not_found" ||
    e.kind === "conflict" ||
    e.kind === "invalid" ||
    e.kind === "unauthenticated";
  return rejected ? { status: "rejected", error: e } : { status: "unclear", error: e };
}

export async function acknowledgeAttention(
  missionId: MissionId,
  a: Attention,
): Promise<AttentionOutcome> {
  return outcome(await acknowledgeItem(missionId, a));
}

export async function resolveAttention(
  missionId: MissionId,
  a: Attention,
  actionText: string,
): Promise<AttentionOutcome> {
  return outcome(await resolveItem(missionId, a, actionText));
}

export const ACTION_TEXT_MAX = 200;

/** "Marked booked by Mira K. 10:52Z · ref NL-48213 · ‘Called the Northlight ops desk.’" */
export function resolutionRecord(a: Attention): string | null {
  const r = a.resolution;
  if (!r) return null;
  // Keys and the operator's own action text alike (U32): read as text here.
  const action = actionText(r.action);
  const what = action.includes("not_booked")
    ? "Marked not booked"
    : action.includes("book") || action.includes("attest")
      ? "Marked booked"
      : action.replaceAll("_", " ").replace(/^./, (c) => c.toUpperCase());
  return [
    `${what} by ${r.actor.name ?? "an operator"} ${formatHourMinute(r.at)}`,
    r.provider_reference ? `ref ${r.provider_reference}` : null,
    r.note ? `‘${r.note}’` : null,
  ]
    .filter((p): p is string => p !== null)
    .join(" · ");
}

/** One "what to do" line per conflict (U32). */
export function whatToDo(a: Attention): Readonly<{ text: string; plan: boolean }> {
  const provider = a.provider?.name ?? "the provider";
  switch (a.conflict) {
    case "cancel_failed":
      return {
        text: `Check with ${provider} that the pass is canceled. If it can't be, keep it and record what you did.`,
        plan: false,
      };
    case "late_confirmation":
      return {
        text: `${provider} booked it after it was marked not booked. Cancel it with ${provider} or use the pass, then record what you did.`,
        plan: false,
      };
    case "contradicts_attestation":
      return {
        text: "Don't count on this contact. Re-plan the spacecraft if it needs this contact.",
        plan: true,
      };
    // U84: a fault in Cadence, not the booking; only the Cadence team can fix it.
    case "replay_id_conflict":
      return {
        text: "Tell the team that runs Cadence for you, and send them the details. Nothing in the console fixes this.",
        plan: false,
      };
    // pass_resolution only: other sources have their own blocks (settlement, provider change, …).
    case "unsettled":
    case "generation_not_applied":
    case "apply_failed":
    case "apply_stalled":
    case "approval_required":
    case "acknowledgment_required":
    case "configuration_failure":
    case "not_started":
    case "missed":
    case "journal_near_full":
    case "frames_dropped":
    case "journal_disk":
    case "quarantined":
    case "listener_refusal":
    case "outcome_unknown":
    // provider_ephemeris (#972) words its own row.
    case "norad_id_missing":
    case "failed":
    case "not_ready":
    // relay_refusal's causes (#1211): its own row words them, never this switch.
    case "circuit_open":
    case "partition_not_running":
    case "partition_outcome_unknown":
    case "relay_handoff_expired":
    case "unknown":
    case null:
    default:
      return { text: `Check the booking with ${provider}, then record what you did.`, plan: false };
  }
}

/** U20/U32 words for a write that didn't land. `refresh` asks the caller to reload the pass. */
export function attentionErrorWords(error: ApiError): Readonly<{ text: string; refresh: boolean }> {
  if (isError(error, "attention_item_not_found") || isError(error, "attention_item_not_open"))
    return { text: "This was already resolved.", refresh: true };
  if (error.kind === "forbidden")
    return {
      text: "Nothing changed: you can't act on attention items for this mission.",
      refresh: false,
    };
  const message = "message" in error ? error.message : "the server didn't say why";
  return { text: `Nothing changed: ${message.replace(/[.!?]+$/, "")}.`, refresh: false };
}

/** §11 L14 / U44: the three decisions on a provider change. */
export type ChangeDecision = "approve" | "reject" | "acknowledge";

export type ChangeOutcome =
  | { status: "done"; item: Attention | null }
  /** Refused: say why; `item` is the current change when the provider changed it again. */
  | {
      status: "refused";
      text: string;
      item?: Attention | null;
      reasonError?: string;
      /** 409 deadline passed: both decisions go (api 84f58b73d). */
      deadlinePassed?: boolean;
    }
  | { status: "unclear"; text: string };

export const replyReader = d.object({ item: d.nullable(attentionReader) });

/** What a decision needs of a change: from the live attention item or the pass's history. */
export type ChangeTarget = Readonly<{
  id: string;
  proposalHash: string;
  deadlineAt: string | null;
  provider: string | null;
}>;

export const targetOfAttention = (a: Attention): ChangeTarget => ({
  id: a.provider_change?.id ?? a.id,
  proposalHash: a.provider_change?.proposal_hash ?? "",
  deadlineAt: a.deadline_at ?? a.provider_change?.deadline_at ?? null,
  provider: a.provider?.name ?? null,
});

/**
 * The decided line after the signed-in person's own decision (U44): "Approved by Mira K. at 06:52:
 * <reason>." Never their email (U25): with no display name, "by you" (only the decider sees it; ux).
 */
export function decidedLine(
  word: string,
  name: string | null | undefined,
  at: string,
  why: string,
): string {
  const shown = name?.trim();
  return `${word} by ${shown || "you"} at ${at}: ${why.replace(/[.!?]+$/, "")}.`;
}

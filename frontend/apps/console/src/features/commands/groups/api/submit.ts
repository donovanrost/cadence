import {
  decoders as d,
  type MissionId,
  type ApiError,
  type ApiResult,
  type Decoded,
  request,
} from "@/api/index.ts";

/**
 * Command groups (docs/apogee/api/commanding.md §Command groups, DECISIONS #29–#31): preflight,
 * submit and the list. The show shape and decisions live in show.ts.
 */

export type DraftTarget = Readonly<{ spacecraft_id: string; source_endpoint_id: string | null }>;

/** A target's own argument values (B2; api f1bed1880): overrides the command's for that target. */
export type DraftPerTarget = Readonly<{ spacecraft_id: string; argument_values_json: string }>;

export type DraftCommand = Readonly<{
  command_id: string;
  argument_values_json: string;
  per_target?: readonly DraftPerTarget[];
}>;

export type TargetChip = Readonly<{ key: string; value: string | number | readonly string[] }>;

export type Draft = Readonly<{
  title: string;
  log_entry: string;
  targets: readonly DraftTarget[];
  target_query: Readonly<{ chips: readonly TargetChip[]; explicit: readonly string[] }>;
  commands: readonly DraftCommand[];
  not_before: string | null;
  expires_at: string | null;
  priority: number;
  requested_approver_user_id: string | null;
  sent_back_from: string | null;
}>;

/** #60: an operator's acknowledgement of one ackable HOLD, tied to that HOLD's facts. */
export type HoldAck = Readonly<{ key: string; hold_basis: string | null; note: string }>;

export const HOLD_NOTE_MAX = 1000;

/** #61: second_go = "needs a second GO" (two_person only); informational, never blocks. */
export const checkResults = ["go", "second_go", "hold", "no_go"] as const;

export const result = d.oneOf(checkResults);

export const groupStates = [
  "approval_pending",
  "queued",
  "rejected",
  "sent_back",
  "aborted",
] as const;

export const groupsBase = (missionId: MissionId) =>
  `/missions/${encodeURIComponent(missionId)}/command-groups`;

/** Write outcomes (ux U20): rejected = nothing changed; unclear = check, never blind retry. */
export type WriteOutcome<T> =
  | { status: "done"; value: T }
  | { status: "rejected"; error: ApiError }
  | { status: "unclear"; error: ApiError };

export function outcomeOf<T>(result: ApiResult<T>): WriteOutcome<T> {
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

const created = d.object({ id: d.token, state: d.oneOf(groupStates) });

export type Created = Decoded<typeof created>;

export async function submitGroup(
  missionId: MissionId,
  draft: Draft,
  digest: string,
  operationId: string,
  acknowledgedHolds: readonly HoldAck[] = [],
  /** The Compose draft revision this came from: the server deletes that draft if still current. */
  draftRevision: number | null = null,
): Promise<WriteOutcome<Created>> {
  return outcomeOf(
    await request(groupsBase(missionId), created, {
      method: "POST",
      body: {
        ...draft,
        preflight_digest: digest,
        operation_id: operationId,
        acknowledged_holds: acknowledgedHolds,
        ...(draftRevision === null ? {} : { draft_revision: draftRevision }),
      },
    }),
  );
}

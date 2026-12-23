import {
  decoders as d,
  type Decoded,
  type MissionId,
  type ApiResult,
  request,
} from "@/api/index.ts";
import { actor, progressReader as progress } from "./list.ts";
import { type Preflight, preflightReader } from "./preflight.ts";
import { groupStates, groupsBase, type HoldAck, type WriteOutcome, outcomeOf } from "./submit.ts";
import { groupWithdrawnAfterGoReader } from "../withdrawn.ts";
import { catalogRevisionReader } from "../../api.ts";
import { MAX_TARGETS } from "../bounds.ts";
import { expiryReader } from "../expiryReader.ts";
import { groupUplinkReader } from "@/features/contacts/readiness.ts";
import {
  targetReader,
  eventReader,
  command,
  reason,
  targetsPage,
  eventsPage,
} from "./targetsEvents.ts";

export const decisionKinds = ["go", "go_excluding", "send_back", "no_go"] as const;

/** Everything a group read and its push both carry (the push has no targets or events, #795). */
export const groupShape = {
  id: d.token,
  state: d.oneOf(groupStates),
  title: d.string,
  requested_by: actor,
  requested_at: d.timestamp,
  requested_approver_user_id: d.nullable(d.token),
  member_count: d.integer,
  target_count: d.integer,
  command_count: d.integer,
  second_go_required: d.boolean,
  awaiting_me: d.boolean,
  operation_id: d.nullable(d.string),
  review_token: d.string,
  /** The members' catalog revision ("Catalog rev 14"), null when none records it. */
  catalog_revision: catalogRevisionReader,
  log_entry: d.nullable(d.string),
  sent_back_from: d.nullable(d.token),
  commands: d.array(command, 16),
  /** U75: set once any member ended expired. */
  expiry: expiryReader,
  release: d.nullable(
    d.object({
      not_before: d.nullable(d.timestamp),
      expires_at: d.nullable(d.timestamp),
      priority: d.nullable(d.integer),
    }),
  ),
  policy: d.nullable(
    // bound: at most 4 reason kinds (twoPersonReasonKeys) for each of 16 commands (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
    d.object({ second_go_required: d.boolean, reasons: d.optional(d.array(reason, 100)) }),
  ),
  decision: d.nullable(
    d.object({
      kind: d.knownText(decisionKinds),
      // The size guard's max_targets (5,000) bounds it; the server validates each id.
      // bound: a decision excludes targets of the group: a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
      excluded: d.optional(d.array(d.token, MAX_TARGETS)),
      note: d.nullable(d.string),
    }),
  ),
  decided_by: d.nullable(actor),
  decided_at: d.nullable(d.timestamp),
  aborted_by: d.nullable(actor),
  aborted_at: d.nullable(d.timestamp),
  // free-text: the operator's own sentence
  abort_reason: d.nullable(d.string),
  /** E2 (#1042): the targets flagged across the whole group, and the newest decision; null with none. */
  withdrawn_after_go: groupWithdrawnAfterGoReader,
  progress,
  finished: d.optional(d.boolean),
  uplink: d.optional(d.nullable(groupUplinkReader)),
  targets_page: targetsPage,
  events_page: eventsPage,
};

/**
 * The group read (#795): the first targets (at most 100, in target order) and the latest events
 * (at most 50, oldest first), with their pages' totals; `groups/pages.ts` reads the rest.
 */
export const groupReader = d.object({
  ...groupShape,
  // bound: the first targets page, at most 500 (apps/cadence_commanding/lib/cadence/commanding/command_group_views/page.ex:31)
  targets: d.array(targetReader, 500),
  // bound: the first events page, at most 200 (apps/cadence_commanding/lib/cadence/commanding/command_group_views/page.ex:33)
  events: d.array(eventReader, 200),
});

export type Group = Decoded<typeof groupReader>;

const one = (missionId: MissionId, id: string) =>
  `${groupsBase(missionId)}/${encodeURIComponent(id)}`;

export function fetchGroup(
  missionId: MissionId,
  id: string,
  signal?: AbortSignal,
): Promise<ApiResult<Group>> {
  return request(one(missionId, id), groupReader, signal ? { signal } : {});
}

/** Preflight re-run at review (A2), with `changed_since_submit`. */
export function fetchReview(
  missionId: MissionId,
  id: string,
  signal?: AbortSignal,
): Promise<ApiResult<Preflight>> {
  return request(`${one(missionId, id)}/preflight`, preflightReader, signal ? { signal } : {});
}

export type DecisionKind = (typeof decisionKinds)[number];

export type Decision = Readonly<{
  kind: DecisionKind;
  excluded: readonly string[];
  note: string;
  expectedReview: string;
  /** #61: the approver's acks for HOLDs the author's acks don't cover (GO kinds only). */
  acknowledgedHolds?: readonly HoldAck[];
}>;

/**
 * #1051 part 4: the decision answer is a summary of the group as decided, with the group read's
 * own encodings for these six fields; the full read carries them too, so either decodes.
 */
export const decisionSummaryReader = d.object({
  id: groupShape.id,
  state: groupShape.state,
  decision: groupShape.decision,
  decided_by: groupShape.decided_by,
  decided_at: groupShape.decided_at,
  review_token: groupShape.review_token,
});

export type DecisionSummary = Decoded<typeof decisionSummaryReader>;

export async function decide(
  missionId: MissionId,
  id: string,
  decision: Decision,
): Promise<WriteOutcome<DecisionSummary>> {
  return outcomeOf(
    await request(`${one(missionId, id)}/decision`, decisionSummaryReader, {
      method: "POST",
      body: {
        kind: decision.kind,
        excluded: decision.excluded,
        note: decision.note,
        expected_review: decision.expectedReview,
        acknowledged_holds: decision.acknowledgedHolds ?? [],
      },
    }),
  );
}

export async function abortGroup(
  missionId: MissionId,
  id: string,
  reason: string,
): Promise<WriteOutcome<Group>> {
  return outcomeOf(
    await request(`${one(missionId, id)}/abort`, groupReader, {
      method: "POST",
      body: { reason },
    }),
  );
}

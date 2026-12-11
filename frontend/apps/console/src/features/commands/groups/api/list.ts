import {
  decoders as d,
  type Reader,
  DecodeError,
  type Decoded,
  type MissionId,
  type ApiResult,
  request,
  requestPage,
} from "@/api/index.ts";
import { groupStates, groupsBase } from "./submit.ts";
import { expiryReader } from "../expiryReader.ts";
import { groupUplinkReader } from "@/features/contacts/readiness.ts";
import type { CommandFilters } from "../../list/filters.ts";

export const memberStages = [
  "awaiting_go",
  "queued_for_contact",
  "radiating",
  "executed",
  "verified",
  "no_verifier",
  "verify_failed",
  "release_failed",
  "indeterminate",
  "canceled",
  "rejected",
  "excluded",
] as const;

export type MemberStage = (typeof memberStages)[number];

export const memberStage = d.oneOf(memberStages);

/** `{stage: target count}`: keys must be known stages. */
export const progressReader: Reader<Partial<Record<MemberStage, number>>> = (value, path = "") => {
  if (typeof value !== "object" || value === null || Array.isArray(value))
    throw new DecodeError(path, "object");
  const out: Partial<Record<MemberStage, number>> = {};
  for (const [key, count] of Object.entries(value))
    out[memberStage(key, `${path}.${key}`)] = d.integer(count, `${path}.${key}`);
  return out;
};

export type GroupState = (typeof groupStates)[number];

/** commanding's own actor shape (`actor_kind` + `user_id`, not the shared entity actor). */
export const actor = d.object({
  actor_kind: d.knownText(["user", "system", "service"] as const),
  user_id: d.nullable(d.token),
});

export const groupRow = d.object({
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
  /** U68 (api d33d48f11): 0..9, lower sooner; null for very old groups. Optional until shipped. */
  priority: d.optional(d.nullable(d.integer)),
  expiry: expiryReader,
  // cfef9e9a: null unless state is queued. `finished` = every target final (not success).
  progress: d.optional(d.nullable(progressReader)),
  finished: d.optional(d.nullable(d.boolean)),
  /** U33: the pass this group is queued for and its readiness; null with no pass yet. */
  uplink: d.optional(d.nullable(groupUplinkReader)),
});

export type GroupRow = Decoded<typeof groupRow>;

export type GroupListQuery = Readonly<{
  awaitingMe?: boolean;
  mine?: boolean;
  operationId?: string;
  states?: readonly GroupState[];
}>;

const groupList = d.object({ groups: d.array(groupRow, 1_000) });

/** `{data: {groups: [...]}}`; the screens want the rows. */
export async function fetchGroups(
  missionId: MissionId,
  query: GroupListQuery,
  signal?: AbortSignal,
): Promise<ApiResult<readonly GroupRow[]>> {
  const p = new URLSearchParams();
  if (query.awaitingMe) p.set("awaiting_me", "true");
  if (query.mine) p.set("mine", "true");
  if (query.operationId) p.set("operation_id", query.operationId);
  if (query.states?.length) p.set("state", query.states.join(","));
  const qs = p.toString();
  const result = await request(
    `${groupsBase(missionId)}${qs ? `?${qs}` : ""}`,
    groupList,
    signal ? { signal } : {},
  );
  return result.ok ? { ok: true, value: result.value.groups } : result;
}

/** A5c (api ccddc894b): pages of 100, newest first, with q/target/stage applied by the server. */
const PAGE = 100;

const pageReader = d.object({ groups: d.array(groupRow, PAGE) });

export function fetchGroupPage(
  missionId: MissionId,
  f: CommandFilters,
  cursor: string | null,
  signal?: AbortSignal,
) {
  const p = new URLSearchParams({ limit: String(PAGE) });
  if (f.q) p.set("q", f.q);
  if (f.target) p.set("target", f.target);
  if (f.stages.length) p.set("stage", f.stages.join(","));
  if (f.withdrawnRevision) p.set("withdrawn_revision", f.withdrawnRevision);
  if (cursor) p.set("cursor", cursor);
  return requestPage(
    `${groupsBase(missionId)}?${p.toString()}`,
    pageReader,
    signal ? { signal } : {},
  );
}

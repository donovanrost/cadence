import { MAX_TARGETS } from "../bounds.ts";
import type { MissionId } from "@/api/index.ts";
import { resolvedArgumentsReader } from "../resolved.ts";
import { withdrawnTargetFields } from "../withdrawn.ts";
import {
  scid as scidReader,
  decoders as d,
  request,
  type ApiResult,
  type Decoded,
  type Reader,
  isKnown,
  type Unrecognized,
} from "@/api/index.ts";
import { type Draft, result, checkResults, groupsBase } from "./submit.ts";
import { endpointFailure, endpointFailures, route } from "./endpoints.ts";
export type CheckResult = (typeof checkResults)[number];

const memberFailure = d.object({
  position: d.integer,
  command_id: d.token,
  // free-text: preflight's catalog failure key, worded in checks.ts with a fallback
  reason: d.token,
});
export type MemberFailure = Decoded<typeof memberFailure>;
/** Identity failures are one code per target; catalog failures list the failing commands. */
const failureReason: Reader<string | readonly MemberFailure[]> = (value, path = "") =>
  typeof value === "string" ? d.token(value, path) : d.array(memberFailure, 16)(value, path);

const nextContact = d.object({
  // free-text: a station call sign, not a vocabulary
  station_code: d.string,
  /** f57e5fff: the station's ref, to name its provider from the stations index. */
  ground_station_ref: d.optional(d.nullable(d.token)),
  aos: d.timestamp,
  los: d.timestamp,
});
export type NextContact = Decoded<typeof nextContact>;
export type EndpointFailure = (typeof endpointFailures)[number];
export type UplinkRoute = Decoded<typeof route>;

const perTarget = d.object({
  spacecraft_id: d.token,
  result,
  reason: d.optional(d.nullable(failureReason)),
  next_contact: d.optional(d.nullable(nextContact)),
  routes: d.optional(d.cut(route, 100, "Uplink routes")),
  ...withdrawnTargetFields,
});

/** commanding.md: why a group needs a second GO (DECISIONS #61). */
export const twoPersonReasonKeys = [
  "hazardous_command",
  "critical_command",
  "policy_hint",
  "fleet_reach",
] as const;
const twoPersonReason = d.object({
  key: d.knownText(twoPersonReasonKeys),
  command_id: d.optional(d.token),
  name: d.optional(d.string),
  targets: d.optional(d.integer),
  threshold: d.optional(d.integer),
});
export type TwoPersonReason = Decoded<typeof twoPersonReason>;

/** One reader for every check's evidence: each check fills its own keys (the rest are absent). */
export const evidence = d.object({
  count: d.optional(d.integer),
  // The conflicting request ids are not read: no screen draws them (the check says the `count`), so
  // there is no list here to cut (QA-2416, R133).
  until: d.optional(d.nullable(d.timestamp)),
  // bound: at most 4 reason kinds (twoPersonReasonKeys) for each of 16 commands (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
  reasons: d.optional(d.array(twoPersonReason, 100)),
  max_targets: d.optional(d.integer),
  max_commands: d.optional(d.integer),
  max_members: d.optional(d.integer),
  targets: d.optional(d.integer),
  commands: d.optional(d.integer),
  /** #546 (D4): a target's composition has more than one catalog; absent until then. */
  composed: d.optional(d.boolean),
});

/** commanding.md preflight: the checks the console labels; a newer one still shows, by its key. */
export const checkKeys = [
  "identity",
  "catalog",
  "size",
  "conflicts",
  "contact",
  "two_person",
  "changed_since_submit",
  // U109 (#546): a target on a composition that's no longer approved; label "Composition".
  "model_approval_withdrawn",
] as const;
export type CheckKey = (typeof checkKeys)[number];
/** A check's key as text: acks and lists key by it, and an ack sends it back to the server. */
export const checkKeyText = (key: CheckKey | Unrecognized): string =>
  isKnown(key) ? key : key.unrecognized;

const check = d.object({
  key: d.knownText(checkKeys),
  result,
  // bound: a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
  per_target: d.array(perTarget, MAX_TARGETS),
  evidence,
  /** DECISIONS #60: null unless HOLD. false = hard (clear it); true = an operator may ack it. */
  ackable: d.optional(d.nullable(d.boolean)),
  /** That HOLD's facts, hashed: an ack counts only while it still matches. */
  hold_basis: d.optional(d.nullable(d.string)),
});
export type PreflightCheck = Decoded<typeof check>;

/** U51 (api): a catalog revision as preflight names it; label is set whenever the revision exists. */
const revision = d.object({ number: d.nullable(d.integer), label: d.nullable(d.string) });
/** One verifier as the catalog defines it (commanding.md command.verifiers; the rest unread). */
const verifier = d.object({
  id: d.token,
  name: d.string,
  phase: d.knownText(["acceptance", "start", "completion", "custom"] as const),
  timeout_ms: d.nullable(d.integer),
});
/**
 * U51: one group per distinct verifier set for a command, largest first; `verifiers: []` is "no
 * verifier". Targets with that command's Catalog NO-GO are in no group.
 */
export const verifierGroupReader = d.object({
  // bound: at most 64 verifiers per command, refused at import (see commands/api.ts)
  verifiers: d.array(verifier, 64),
  // bound: at most one catalog revision per target, and a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
  catalog_revisions: d.array(revision, MAX_TARGETS),
  // bound: targets of one request: a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
  spacecraft_ids: d.array(d.token, 10_000),
});
export type VerifierGroup = Decoded<typeof verifierGroupReader>;
export type CatalogRevision = Decoded<typeof revision>;

export const preflightReader = d.object({
  valid: d.boolean,
  digest: d.nullable(d.string),
  members: d.integer,
  second_go_required: d.nullable(d.boolean),
  // bound: a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
  targets: d.array(
    d.object({
      index: d.integer,
      spacecraft_id: d.token,
      source_endpoint_id: d.nullable(d.token),
      name: d.nullable(d.string),
      scid: d.nullable(scidReader),
      /** The same route resolution as the endpoint picker's. */
      failure: endpointFailure,
      /** U51: the revision its commands resolve to; null = unresolved (already a Catalog NO-GO). */
      catalog_revision: d.optional(d.nullable(revision)),
    }),
    MAX_TARGETS,
  ),
  checks: d.array(check, 20),
  /** U51: per command (by stack position), how each group of targets verifies it. */
  commands: d.optional(
    d.array(
      d.object({
        position: d.integer,
        command_id: d.token,
        // bound: one group per distinct verifier set, at most one per target: a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
        verifier_groups: d.array(verifierGroupReader, MAX_TARGETS),
        resolved_arguments: resolvedArgumentsReader,
      }),
      16,
    ),
  ),
});
export type Preflight = Decoded<typeof preflightReader>;

export function fetchPreflight(
  missionId: MissionId,
  draft: Draft,
  signal?: AbortSignal,
): Promise<ApiResult<Preflight>> {
  return request(`${groupsBase(missionId)}/preflight`, preflightReader, {
    method: "POST",
    body: draft,
    ...(signal ? { signal } : {}),
  });
}

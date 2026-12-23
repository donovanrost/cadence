import { decoders as d, scid as scidReader, type Reader, DecodeError } from "@/api/index.ts";
import { memberStage as stage } from "./list.ts";
import { releaseRefusalReader } from "../release.ts";
import { withdrawnAfterGoReader } from "../withdrawn.ts";
import { significance } from "../../api.ts";
import { verifierGroupReader } from "./preflight.ts";
import { resolvedArgumentsReader } from "../resolved.ts";
import { MAX_MEMBERS, MAX_TARGETS } from "../bounds.ts";
import { releaseCode, raw } from "./release.ts";

/** commanding.md: why a member ended without radiating (or null). */
export const endReasons = [
  "aborted",
  "release_basis_changed",
  "earlier_command_failed",
  "expired",
  "catalog_changed",
  // L22 (api, ux U40): released never; the spacecraft was archived after preview.
  "spacecraft_archived",
  // E2 (#546, #1019): an unattended release refused it; the model's approval was withdrawn after GO.
  "model_approval_withdrawn_after_go",
  "excluded_at_review",
  "canceled",
  "rejected",
] as const;

/** Group request-log event kinds the log words; an unknown kind keeps the server's word. */
export const eventKinds = [
  "submitted",
  "approved",
  "approved_with_exclusions",
  "sent_back",
  "rejected",
  "note",
  "aborted",
  "hold_acknowledged",
  "member_canceled",
  "member_failed",
  "completed",
  // U46 (api): an operator released armed groups into a named contact.
  "released_on_contact",
  // U75 (api be3fa592b): once per request, at its expires_at, when members ended expired.
  "expired",
] as const;

/** #795: why a failed member failed, from the same fact its member_failed event states. */
export const failureReasons = ["release_failed", "verify_failed", "verify_timed_out"] as const;

export const member = d.object({
  position: d.integer,
  target_index: d.integer,
  request_id: d.token,
  command_id: d.token,
  command_name: d.nullable(d.string),
  stage,
  end_reason: d.nullable(d.knownText(endReasons)),
  failure_reason: d.nullable(d.knownText(failureReasons)),
  verify_by: d.nullable(d.timestamp),
  /** api 3438b783c: when it verified, timed out or failed (null when it doesn't apply). */
  verified_at: d.optional(d.nullable(d.timestamp)),
  timed_out_at: d.optional(d.nullable(d.timestamp)),
  failed_at: d.optional(d.nullable(d.timestamp)),
  occurred_at: d.nullable(d.timestamp),
  /** U46: its latest named-release stop; a window-closed stop leaves it queued. */
  release_refusal: d.optional(d.nullable(releaseRefusalReader)),
});

export const targetReader = d.object({
  /** #795: its place in the group's target order (what the targets read pages by). */
  index: d.integer,
  spacecraft_id: d.token,
  name: d.nullable(d.string),
  scid: d.nullable(scidReader),
  /** Where the matrix draws it (QA-5003): the craft's plane, slot and phase; null when it has none. */
  placement: d.object({
    plane: d.nullable(d.integer),
    slot: d.nullable(d.integer),
    phase_deg: d.nullable(d.number),
  }),
  stage,
  members: d.array(member, 16),
  last_event_at: d.nullable(d.timestamp),
  /** E2 (#1042): its craft's model approval was withdrawn after the GO its waiting uplinks had. */
  withdrawn_after_go: d.nullable(withdrawnAfterGoReader),
  /** Waiting on its contact behind a release whose outcome is unknown: "Needs you" shows it. */
  blocked: d.optional(
    d.nullable(
      d.object({
        reason: d.knownText(["lane_release_uncertain"] as const),
        command_request_id: d.optional(d.token),
      }),
    ),
  ),
});

export const command = d.object({
  position: d.integer,
  command_id: d.token,
  name: d.nullable(d.string),
  significance,
  critical: d.boolean,
  hazardous: d.boolean,
  argument_values_json: d.string,
  /** U51 (api): how each group of targets verifies it, from each member's pinned revision. */
  // bound: one group per distinct verifier set, at most one per target: a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
  verifier_groups: d.optional(d.array(verifierGroupReader, MAX_TARGETS)),
  /** U68 R1: where the server's value differs from what was entered. */
  resolved_arguments: resolvedArgumentsReader,
  // api f1bed1880: each target's own values ([] when none); optional for older reads.
  per_target: d.optional(
    // bound: a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
    d.array(d.object({ spacecraft_id: d.token, argument_values_json: d.string }), MAX_TARGETS),
  ),
});

export const reason = d.object({
  key: d.token,
  command_id: d.optional(d.token),
  name: d.optional(d.string),
  targets: d.optional(d.integer),
  threshold: d.optional(d.integer),
});

/** `submitted` counts uplinks; `completed` (#51) tallies final outcomes `{verified: 3, …}`. */
const eventMembers: Reader<number | Readonly<Record<string, number>>> = (value, path = "") => {
  if (typeof value === "number") return d.integer(value, path);
  if (typeof value !== "object" || value === null || Array.isArray(value))
    throw new DecodeError(path, "integer or object");
  const out: Record<string, number> = {};
  for (const [key, count] of Object.entries(value))
    out[d.token(key, `${path}.${key}`)] = d.integer(count, `${path}.${key}`);
  return out;
};

/**
 * An event's actor (commanding.md §Timeline events): a person `{actor_kind: "user", user_id}`, or
 * `{actor_kind: "system"}` with no user for #51 member_failed/completed. The log names the
 * system "Cadence".
 */
const eventActor = d.variant("actor_kind", {
  user: d.object({ actor_kind: d.oneOf(["user"] as const), user_id: d.token }),
  system: d.object({ actor_kind: d.oneOf(["system"] as const) }),
});

/** #51 failure reasons and `completed` outcome keys (commanding.md; L22 adds spacecraft_archived). */
export const outcomeKeys = [
  "verified",
  "no_verifier",
  "verify_failed",
  "verify_timed_out",
  "catalog_changed",
  "release_failed",
  "spacecraft_archived",
  "canceled",
  "rejected",
] as const;

export const eventReader = d.object({
  id: d.token,
  kind: d.knownText(eventKinds),
  actor: d.nullable(eventActor),
  at: d.timestamp,
  payload: d.nullable(
    d.object({
      note: d.optional(d.nullable(d.string)),
      // One field, two meanings as the log sends it: member_failed's reason key (worded in
      // words.ts) or an operator's abort / cancel sentence, which arrives unrecognized, as said.
      reason: d.optional(d.nullable(d.knownText(outcomeKeys))),
      members: d.optional(eventMembers),
      approved: d.optional(d.integer),
      // bound: a decision excludes targets of the group: a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
      excluded: d.optional(d.array(d.token, MAX_TARGETS)),
      /** A count; `already_started` lists the request ids that kept running. */
      canceled: d.optional(d.integer),
      // bound: request ids that kept running, at most one per member, max_members 20000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
      already_started: d.optional(d.array(d.token, MAX_MEMBERS)),
      command_request_id: d.optional(d.token),
      // hold_acknowledged (#60)
      key: d.optional(d.token),
      hold_basis: d.optional(d.nullable(d.string)),
      at_decision: d.optional(d.boolean),
      // #546 (ca-engineer): the HOLD's evidence as acknowledged; the Composition check names its targets.
      evidence: d.optional(
        // bound: targets of the group: a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
        d.nullable(d.object({ spacecraft_ids: d.optional(d.array(d.token, MAX_TARGETS)) })),
      ),
      // expired (U75): how many went out, and how many it ended.
      sent: d.optional(d.integer),
      not_sent: d.optional(d.integer),
      // member_failed (#51)
      spacecraft_id: d.optional(d.token),
      position: d.optional(d.integer),
      later_members_stopped: d.optional(d.integer),
      // released_on_contact (U46)
      booked: d.optional(d.boolean),
      // bound: a release names at most max_members entries, 20000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
      released_entry_ids: d.optional(d.array(d.token, MAX_MEMBERS)),
      // bound: a release names at most max_members entries, 20000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
      not_attempted_entry_ids: d.optional(d.array(d.token, MAX_MEMBERS)),
      realized_contact_id: d.optional(d.token),
      stopped: d.optional(
        d.nullable(
          d.object({
            command_queue_entry_id: d.token,
            reason: d.optional(d.object({ code: releaseCode, details: d.optional(raw) })),
          }),
        ),
      ),
    }),
  ),
});

/** #795: how many targets there are and a revision that moves with any target's stage. */
export const targetsPage = d.object({
  total: d.integer,
  /** #1064: the targets with no name across the whole group, whatever the page. */
  unnamed: d.integer,
  revision: d.integer,
  next_cursor: d.nullable(d.string),
});

/** #795: how many events there are; a push carrying a new total means new events. */
export const eventsPage = d.object({ total: d.integer, next_cursor: d.nullable(d.string) });

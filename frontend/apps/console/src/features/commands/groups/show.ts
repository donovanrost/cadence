import { decoders as d, type Decoded, isKnown, type Unrecognized } from "@/api/index.ts";
import {
  groupShape,
  command,
  targetReader,
  member,
  eventReader,
  eventKinds,
  outcomeKeys,
} from "./api/index.ts";

/** One group (commanding.md §GET /command-groups/:id): Approve and Uplink & verify read this. */

export { memberStages, type MemberStage } from "./api/index.ts";
export type EventKind = (typeof eventKinds)[number];
export type GroupMember = Decoded<typeof member>;
export type GroupTarget = Decoded<typeof targetReader>;
export type GroupCommand = Decoded<typeof command>;
export type OutcomeKey = (typeof outcomeKeys)[number];
/** A log reason as text: member_failed's key, or an operator's abort / cancel sentence as said. */
export const reasonText = (reason: OutcomeKey | Unrecognized): string =>
  isKnown(reason) ? reason : reason.unrecognized;
export type GroupEvent = Decoded<typeof eventReader>;

/** The group channel's push: the same read without the targets and events (#795). */
export const groupPushReader = d.object(groupShape);
export type GroupPush = Decoded<typeof groupPushReader>;

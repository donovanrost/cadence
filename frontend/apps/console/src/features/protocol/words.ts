import { isKnown, type Unrecognized } from "@/api/index.ts";
import { formatCount, formatShort, plural } from "@/ui";
import type {
  Anomaly,
  AnomalyCause,
  AnomalyCraft,
  AnomalyEndpoint,
  AnomalyKind,
  Finding,
  OpenRefusal,
} from "./api.ts";

/** #1211 (plan on the issue, console-approved): protocol anomaly words, keyed by the wire's keys. */

const KIND_WORDS: Readonly<Record<AnomalyKind, string>> = {
  frame_decode_dropped: "Frames that couldn't be decoded",
  frame_reassembly_error: "Packets that couldn't be put back together from frames",
  frame_sequence_discontinuity: "Frames missing in a virtual channel",
  master_channel_frame_count_discontinuity: "Frames missing on the master channel",
  partial_packet_on_frame_count_discontinuity: "Packets cut short by missing frames",
  orphan_packet_continuation: "Packet continuations with no start",
  first_header_pointer_resynchronization: "Frames resynchronized on the first header pointer",
  continuation_decode_failed: "Packet continuations that couldn't be decoded",
  invalid_space_packet: "Packets that aren't valid space packets",
  oid_validation_failed: "Packets that failed identity validation (OID)",
  scid_mismatch: "Frames for another SCID",
  relay_origin_archived: "Relayed packets for an archived spacecraft",
  relay_origin_unroutable:
    "Relayed packets for a spacecraft the running configuration doesn't take",
  relay_origin_unavailable: "Relayed packets refused",
};

const sentenceCase = (key: string) =>
  key.replaceAll("_", " ").replace(/^\w/, (c) => c.toUpperCase());

/** A kind in words; one this console doesn't know yet reads as its own key, never dropped. */
export function kindWords(kind: AnomalyKind | Unrecognized): string {
  return isKnown(kind) ? KIND_WORDS[kind] : sentenceCase(kind.unrecognized);
}

/** Why a relay's packets for an origin craft were refused: one craft's form, then several's. */
const CAUSE_WORDS: Readonly<Record<AnomalyCause, readonly [string, string]>> = {
  circuit_open: [
    "Cadence had already stopped trying its partition",
    "Cadence had already stopped trying their partitions",
  ],
  partition_not_running: ["its partition isn't running", "their partitions aren't running"],
  partition_outcome_unknown: [
    "its partition didn't answer in time",
    "their partitions didn't answer in time",
  ],
  relay_handoff_expired: ["the hand-off ran out of time", "the hand-offs ran out of time"],
  unknown: [
    "the hand-off failed and Cadence didn't record why",
    "the hand-offs failed and Cadence didn't record why",
  ],
};
/** Console's ruling (#1211): an unrecognized cause is said honestly, not as "not responding". */
const UNRECOGNIZED_CAUSE = "refused for a reason Cadence doesn't recognize";

/** The cause in words; null for a kind that has none. `several`: for a group of crafts. */
export function causeWords(
  cause: AnomalyCause | Unrecognized | null,
  several = false,
): string | null {
  if (cause === null) return null;
  return isKnown(cause) ? CAUSE_WORDS[cause][several ? 1 : 0] : UNRECOGNIZED_CAUSE;
}

/** 'EARENDIL-014 (SCID 21)'; an unresolved part is dropped, never replaced by an id (U25). */
export function craftName(c: AnomalyCraft | null): string {
  if (c === null) return "No spacecraft";
  if (c.name && c.scid !== null) return `${c.name} (SCID ${c.scid})`;
  if (c.name) return c.name;
  return c.scid !== null ? `SCID ${c.scid}` : "A spacecraft Cadence can't name";
}

/** An endpoint's label; an unresolved one is said, never its id (U25). */
export function endpointName(e: AnomalyEndpoint | null): string {
  return e?.label ?? "an unnamed endpoint";
}

/**
 * P1's headline: the kind, its cause, how many spacecraft, and the span. Never the row count:
 * while a circuit is open every evidence writes one (ops.md).
 */
export function findingHeadline(f: Finding): string {
  const cause = causeWords(f.cause, f.spacecraft_count > 1);
  const span = `${formatShort(new Date(f.first_seen))} – ${formatShort(new Date(f.last_seen))}`;
  return [kindWords(f.kind), cause, plural(f.spacecraft_count, "spacecraft", "spacecraft"), span]
    .filter((w): w is string => w !== null)
    .join(" · ");
}

/** The named crafts of a finding, with how many more there are past the 20 the read names. */
export function findingCrafts(f: Finding): string {
  const named = f.spacecraft.map(craftName).join(", ");
  const more = f.spacecraft_count - f.spacecraft.length;
  return more > 0 ? `${named} and ${formatCount(more)} more` : named;
}

/**
 * The list's Detail cell: what the allowlisted detail says, in words. Relay kinds: the packets and,
 * when refused, why; a SCID mismatch: what was expected and seen; frame kinds: the channel and
 * frame when known. Empty when the row says nothing more.
 */
export function detailWords(a: Anomaly): string {
  const d = a.detail;
  const packets = d.packets == null ? null : plural(d.packets, "packet");
  if (isKnown(a.kind) && a.kind.startsWith("relay_origin_")) {
    const why = a.kind === "relay_origin_unavailable" ? causeWords(a.cause) : null;
    return [packets, why].filter((w): w is string => w !== null).join(" · ");
  }
  if (a.kind === "scid_mismatch" && d.expected_scid != null && d.observed_scid != null)
    return `Expected SCID ${d.expected_scid}, saw ${d.observed_scid}`;
  const vc = a.vcid === null ? null : `VC ${a.vcid}`;
  const frame = a.frame_seq === null ? null : `frame ${formatCount(a.frame_seq)}`;
  return [vc, frame].filter((w): w is string => w !== null).join(" · ");
}

export type RefusalLine = Readonly<{ key: string; text: string; count: number; since: string }>;

/**
 * Now's open relay refusals, grouped by (relay, cause) (rule 7): one line per relay and reason,
 * naming the craft when it's one, counting them when several, with the earliest `since`.
 */
export function refusalLines(refusals: readonly OpenRefusal[]): RefusalLine[] {
  const groups = new Map<string, OpenRefusal[]>();
  for (const r of refusals) {
    const c = r.cause === null ? "" : isKnown(r.cause) ? r.cause : r.cause.unrecognized;
    const key = `${r.relay.id}|${c}`;
    groups.set(key, [...(groups.get(key) ?? []), r]);
  }
  return [...groups.entries()]
    .map(([key, rs]) => {
      const first = rs[0];
      const since = rs.reduce((a, r) => (r.since < a ? r.since : a), first?.since ?? "");
      const several = rs.length > 1;
      const who = several
        ? plural(rs.length, "spacecraft", "spacecraft")
        : craftName(first?.spacecraft ?? null);
      const why = causeWords(first?.cause ?? null, several) ?? UNRECOGNIZED_CAUSE;
      const relay = endpointName(first?.relay ?? null);
      return {
        key,
        count: rs.length,
        since,
        text: `Telemetry from ${who} isn't getting through ${relay}: ${why} (since ${formatShort(new Date(since))}).`,
      };
    })
    .sort((a, b) => b.count - a.count || (a.since < b.since ? -1 : 1));
}

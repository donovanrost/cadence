import { isKnown, type Unrecognized } from "@/api/index.ts";
import { formatDuration, type OpState } from "@/ui";
import { valueLine } from "../sample/words.ts";
import type { Effective, Observation, TimeAxis, Validity } from "./api.ts";

/**
 * #695 (plan on the issue, console-approved; telemetry's answers): raw observation words. A row
 * speaks in `effective` (what the charts use); the filter chips are the recorded states. A
 * non-canonical row isn't in the charts; limit checks ran live at ingest and a later mark doesn't
 * undo them, so nothing here says limits.
 */

const sentenceCase = (key: string) =>
  key.replaceAll("_", " ").replace(/^\w/, (c) => c.toUpperCase());

const EFFECTIVE: Readonly<Record<Effective, { state: OpState; word: string }>> = {
  canonical: { state: "nominal", word: "In the charts" },
  not_selected: { state: "off", word: "Not in the charts: replaced by a decision" },
  superseded: { state: "off", word: "Not in the charts: replaced by a later revision" },
  duplicate: { state: "off", word: "Not in the charts: Cadence uses another copy" },
  conflict: { state: "caution", word: "Not in the charts: conflicts with another record" },
  advisory: { state: "off", word: "Not in the charts: kept for reference" },
};

/** The recorded states, as the filter chips say them ("Recorded as: …"). */
export const VALIDITY_WORDS: Readonly<Record<Validity, string>> = {
  canonical: "Canonical",
  superseded: "Superseded",
  conflict: "Conflict",
  duplicate: "Duplicate",
  advisory: "Advisory",
};

/** What the charts make of a row, as mark + word; with what it was recorded as when that differs. */
export function effectiveView(o: Observation): {
  state: OpState;
  word: string;
  recorded: string | null;
} {
  const e: Effective | Unrecognized = o.effective;
  const view = isKnown(e)
    ? EFFECTIVE[e]
    : { state: "neutral" as const, word: sentenceCase(e.unrecognized) };
  const v: Validity | Unrecognized = o.validity;
  const recordedKey = isKnown(v) ? v : v.unrecognized;
  const effectiveKey = isKnown(e) ? e : e.unrecognized;
  const recorded =
    recordedKey === effectiveKey
      ? null
      : `Recorded as ${(isKnown(v) ? VALIDITY_WORDS[v] : sentenceCase(v.unrecognized)).toLowerCase()}`;
  return { ...view, recorded };
}

/**
 * `+19s after generation` (telemetry, #1270): how long after generation the sample arrived, a
 * measurement and never a verdict, so never "late". Null without a generation time.
 */
export function receiptDelayWords(o: Observation): string | null {
  if (o.receipt_delay_ms === null || o.generation_time === null) return null;
  return `+${formatDuration(Math.max(0, o.receipt_delay_ms) / 1000)} after generation`;
}

/** The engineering value with its unit, or what its state says (the Sample aside's words). */
export const valueWords = (o: Observation, unit: string | null) =>
  valueLine(o.engineering_value, unit);

/** `rev 3`; a backend that doesn't store revisions says so. */
export const revisionWords = (o: Observation) =>
  o.revision === null ? "Not stored" : `rev ${o.revision}`;

/** A non-flight row's tag (`REPLAY`); flight rows carry none. */
export function realmTag(o: Observation): string | null {
  if (isKnown(o.realm)) return o.realm === "flight" ? null : o.realm.toUpperCase();
  return o.realm.unrecognized.toUpperCase();
}

export const AXIS_WORDS: Readonly<Record<TimeAxis, string>> = {
  generation: "Generated",
  receipt: "Received",
};

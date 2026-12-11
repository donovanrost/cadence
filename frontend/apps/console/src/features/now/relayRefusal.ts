import type { RouteLocationRaw } from "vue-router";
import { decoders as d, isKnown } from "@/api/index.ts";
import {
  anomalyCauses,
  causeWords,
  endpointName,
  type AnomalyCause,
} from "@/features/protocol/index.ts";
import { plural, craftLabel } from "@/ui";
import type { Attention } from "./attention.ts";
import { short } from "./attention.ts";
import type { QueueItem } from "./queue.ts";

/**
 * relay_refusal (#1211, #1238; ops.md §attention): a relay's packets for origin craft that Cadence
 * is refusing, one item per (relay endpoint, cause), P2 caution, nothing due. Derived, so there's
 * nothing to acknowledge and it leaves when its group closes (never in `resolved`). Its own
 * fields, spread into the attention reader, all optional (spacecraft_count and last_refused_at
 * are the reader's own, shared with other sources).
 */
export const relayRefusalFields = {
  /** The endpoint the packets arrived on; a null label is never replaced by its id. */
  relay: d.optional(
    d.nullable(
      d.object({
        id: d.token,
        // free-text: the endpoint's label
        label: d.nullable(d.string),
      }),
    ),
  ),
  refusals: d.optional(d.nullable(d.integer)),
  receipts: d.optional(d.nullable(d.knownText(["ok", "degraded"] as const))),
  truncated: d.optional(d.nullable(d.boolean)),
} as const;

type Member = Readonly<{ name: string; scid: number }>;

/** The item's cause from `conflict`, as protocol's words take it. */
function causeOf(a: Attention): AnomalyCause | { unrecognized: string } {
  const c = a.conflict;
  if (c === null) return { unrecognized: "" };
  const key = isKnown(c) ? c : c.unrecognized;
  return anomalyCauses.find((k) => k === key) ?? { unrecognized: key };
}

/** 'Telemetry from 40 spacecraft isn't getting through RELAY-3 downlink'. */
export function relayRefusalTitle(a: Attention, sample: readonly Member[]): string {
  const count = a.spacecraft_count ?? sample.length;
  const one = count === 1 ? sample[0] : undefined;
  const who = one ? craftLabel(one, "sentence") : plural(count, "spacecraft", "spacecraft");
  return `Telemetry from ${who} isn't getting through ${endpointName(a.relay ?? null)}`;
}

/** Why, what's kept, and when it can't be sure: never read as current when it can't know. */
export function relayRefusalSentence(a: Attention): string {
  const several = (a.spacecraft_count ?? 1) > 1;
  const why = causeWords(causeOf(a), several) ?? "refused for a reason Cadence doesn't recognize";
  const parts = [
    `${why.replace(/^\w/, (c) => c.toUpperCase())}.`,
    "Raw evidence is kept and can be replayed.",
  ];
  if (a.receipts && isKnown(a.receipts) && a.receipts === "degraded")
    parts.push("May be out of date: Cadence couldn't read when these spacecraft were last heard.");
  if (a.truncated) parts.push("More than 200 are refused; the list is cut.");
  return parts.join(" ");
}

/** The Now row: the title and action open Telemetry › Protocol on relay refusals. */
export function relayRefusalRow(
  base: Pick<QueueItem, "priority" | "state" | "spacecraftIds">,
  key: string,
  a: Attention,
  sample: readonly Member[],
  since: string | null,
  now: Date = new Date(),
): QueueItem {
  const to: RouteLocationRaw = {
    name: "ops.protocol",
    query: { kind: "relay_origin_unavailable" },
  };
  const meta = [
    since ? `Since ${short(since, now)}` : null,
    a.last_refused_at ? `Last ${short(a.last_refused_at, now)}` : null,
  ]
    .filter(Boolean)
    .join(" · ")
    .toUpperCase();
  return {
    ...base,
    key,
    title: relayRefusalTitle(a, sample),
    titleTo: to,
    sentence: relayRefusalSentence(a),
    meta: meta || null,
    action: { label: "Open in Protocol", to },
  };
}

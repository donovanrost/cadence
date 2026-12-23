import { formatDuration } from "@/ui";
import type { FleetWorstPoint } from "./api.ts";

/** What the words need of a worst point: a full row has it, and so does a layout row (R66). */
export type WorstPointFacts = Pick<FleetWorstPoint, "point_name" | "source" | "evaluated_at">;

/**
 * #927 (#926; ops.md fleet): whether a craft's worst point is a live alarm or a ground-limit
 * result checked at a time, in words. A live alarm (catalog_monitoring) reads "Live alarm": it
 * names the source, never a freshness claim, so it reads the same when the connection is down and
 * freshness stays with the stale marks (rule 4; console's #1246 review). A ground limit reads
 * "Checked 3m 12s ago" from when its evaluation ran (never "evaluated", a developer word), and is
 * never said to be live. A source this console doesn't know claims neither.
 */
export function worstPointWhen(p: WorstPointFacts, now: number): string | null {
  if (p.source === "catalog_monitoring") return "Live alarm";
  if (p.source !== "ground_limit") return null;
  if (p.evaluated_at === null) return "Check time not reported";
  return `Checked ${formatDuration(Math.max(0, now - Date.parse(p.evaluated_at)) / 1000)} ago`;
}

/** 'VBAT · Live alarm' / 'T1 · Checked 3m 12s ago': the point and what it is or when it was checked. */
export function worstPointLabel(p: WorstPointFacts, now: number): string {
  const when = worstPointWhen(p, now);
  return when ? `${p.point_name} · ${when}` : p.point_name;
}

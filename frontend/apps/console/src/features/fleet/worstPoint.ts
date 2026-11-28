import { formatDuration } from "@/ui";
import type { FleetWorstPoint } from "./api.ts";

/**
 * #927 (#926; ops.md fleet): whether a craft's worst point is a live alarm or a ground-limit
 * result checked at a time, in words. A live alarm (catalog_monitoring) reads "Live"; a ground
 * limit "Checked 3m 12s ago" from when its evaluation ran (never "evaluated", a developer word).
 * A ground limit is never said to be live, and a source this console doesn't know claims neither.
 */
export function worstPointWhen(p: FleetWorstPoint, now: number): string | null {
  if (p.source === "catalog_monitoring") return "Live";
  if (p.source !== "ground_limit") return null;
  if (p.evaluated_at === null) return "Check time not reported";
  return `Checked ${formatDuration(Math.max(0, now - Date.parse(p.evaluated_at)) / 1000)} ago`;
}

/** 'EPS.VBAT · Live' / 'EPS.VBAT · Checked 3m 12s ago': the point and when it was true. */
export function worstPointLabel(p: FleetWorstPoint, now: number): string {
  const when = worstPointWhen(p, now);
  return when ? `${p.point_name} · ${when}` : p.point_name;
}

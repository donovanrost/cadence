import { formatHourMinute } from "@/ui";
import type { MissionId } from "@/api/index.ts";
import { computed, type Ref } from "vue";
import { isKnown, useRemoteQuery } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import { fetchFindings, type Finding, type FindingKind, type Findings } from "./api/findings.ts";
/**
 * M22 contact findings for D4 "Needs a decision" (contacts.md §contact-findings): double
 * bookings, bookings into an outage, and coverage gaps over the Contacts window. `message` is the
 * server's sentence; `fix` is null for now, so each row offers `Open in Plan`.
 */
/** Findings over now → now + span; refetched on contacts and stations. */
export function useFindings(missionId: Ref<MissionId>, spanMs: Ref<number>) {
  // A typed key (§12 A4; useRemoteQuery compares by value), so the MissionId stays one.
  const key = computed(() => ({ m: missionId.value, ms: spanMs.value }));
  const query = useRemoteQuery(key, (k, signal) => {
    const now = Date.now();
    return fetchFindings(k.m, { from: new Date(now), to: new Date(now + k.ms) }, signal);
  });
  useMissionInvalidation(missionId, ["contacts", "stations"], query.refetch);
  return query;
}

const TITLE: Readonly<Record<FindingKind, string>> = {
  station_double_booked: "double-booked",
  booked_into_outage: "booked into an outage",
  coverage_gap: "coverage gap",
};

/** Row title: "SVB double-booked 03:20Z", "Coverage gap"; mono ids stay in the message. */
export function findingTitle(f: Finding): string {
  // A kind this console doesn't know reads from its own key (typing §12: knownText keeps it).
  const what = isKnown(f.kind) ? TITLE[f.kind] : f.kind.unrecognized.replaceAll("_", " ");
  const where = f.station?.code ?? f.station?.name ?? null;
  const when = f.at ? ` ${formatHourMinute(f.at)}` : "";
  const text = where ? `${where} ${what}${when}` : `${what}${when}`;
  return text.charAt(0).toUpperCase() + text.slice(1);
}

/** Header meta pieces: "2 conflicts · 1 coverage gap" (only what's non-zero). */
export function findingsMeta(f: Findings | null): string | null {
  if (!f) return null;
  const parts = [
    f.counts.conflicts
      ? `${f.counts.conflicts} ${f.counts.conflicts === 1 ? "conflict" : "conflicts"}`
      : null,
    f.counts.gaps ? `${f.counts.gaps} coverage ${f.counts.gaps === 1 ? "gap" : "gaps"}` : null,
  ].filter((p): p is string => p !== null);
  return parts.length ? parts.join(" · ") : null;
}

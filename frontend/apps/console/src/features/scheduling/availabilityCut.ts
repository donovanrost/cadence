import { decoders } from "@/api";
import { formatCount, plural } from "@/ui";
import type { Availability } from "./api/index.ts";

/**
 * QA-2416 (R133): the station-availability read lists at most 500 stations and, for each, 500
 * windows, and the server bounds neither (`StationAvailability.status/4` reads every station and
 * every window in the next 7 days). When the reader cut any, say so where the bands and the
 * "station down" words are drawn, since a cut list reads as the whole.
 */
export function availabilityCutText(a: Availability | null | undefined): string | null {
  if (!a) return null;
  const parts: string[] = [];
  const stations = decoders.omittedOf(a.stations);
  if (stations > 0)
    parts.push(
      `the first ${formatCount(a.stations.length)} of ${formatCount(a.stations.length + stations)} stations`,
    );
  const partial = a.stations.filter((s) => decoders.omittedOf(s.windows) > 0).length;
  if (partial > 0) parts.push(`${plural(partial, "station")} with only part of their windows`);
  return parts.length === 0 ? null : `Station status covers ${parts.join(", and ")}.`;
}

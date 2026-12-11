import type { LocationQuery } from "vue-router";
import { causeWords, ephemerisCauses, type EphemerisCause } from "./ephemerisReasons.ts";

const text = (v: LocationQuery[string] | undefined): string | null => {
  const one = Array.isArray(v) ? v[0] : v;
  return typeof one === "string" && one !== "" ? one : null;
};

/** The route query's cause and reason (Now's deep link); an unknown cause opens no list. */
export function membersQuery(
  query: LocationQuery,
): { cause: EphemerisCause; reason: string | null } | null {
  const cause = ephemerisCauses.find((c) => c === text(query.cause));
  if (!cause) return null;
  return { cause, reason: cause === "norad_id_missing" ? null : text(query.reason) };
}

/** The list's heading: `Spacecraft without a NORAD id`. */
export const membersHeading = (cause: EphemerisCause) => `Spacecraft ${causeWords[cause]}`;

/** The retry column: an upload is retried, a route re-checked. */
export const retryLabel = (cause: EphemerisCause) =>
  cause === "failed" ? "Next retry" : "Next check";

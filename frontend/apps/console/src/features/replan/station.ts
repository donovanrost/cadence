import { actor as sharedActor, decoders, orNull, type Decoded } from "@/api";
import type { OpState } from "@/ui";

/** Contract: docs/apogee/api/contacts.md "Station availability (S7)". */
const { array, boolean, cut, integer, nullable, object, oneOf, string, timestamp, token } =
  decoders;

// The shared entity (typing §12 A5); provider/simulator reports may carry an actor without a name.
const actor = orNull(sharedActor);
const window = object({
  id: token,
  ground_station_id: token,
  kind: oneOf(["outage", "maintenance", "degraded"]),
  from: timestamp,
  to: nullable(timestamp),
  eta: nullable(timestamp),
  source: oneOf(["operator", "provider", "simulator"]),
  reported_by: actor,
  // free-text: the provider's or operator's reason for the outage.
  reason: nullable(string),
  cleared_at: nullable(timestamp),
});
const status = object({
  ground_station_id: token,
  state: oneOf(["up", "degraded", "down"]),
  since: nullable(timestamp),
  eta: nullable(timestamp),
  source: nullable(oneOf(["operator", "provider", "simulator"])),
  basis: nullable(string),
  // A station's windows over the span grow with reports: read the first 200 and count the rest.
  windows: cut(window, 200, "Station windows"),
});
export const availabilityReader = object({
  status,
  from: timestamp,
  to: timestamp,
  // Windows over a span of up to 31 days have no server limit: read the first 500 and count the rest.
  windows: cut(window, 500, "Station windows in the span"),
});
export const impactReader = object({
  ground_station_id: token,
  from: timestamp,
  to: timestamp,
  passes_hit: integer,
  /** #793: distinct spacecraft across live and lost bookings, over the whole window. */
  spacecraft_count: integer,
  // bound: at most 2,000 reservations read, hit and lost together (apps/cadence_contacts/lib/cadence/contacts/station_impact.ex:15)
  reservation_ids: array(token, 5000),
  // bound: one id per reservation, at most 2,000 (apps/cadence_contacts/lib/cadence/contacts/station_impact.ex:15)
  spacecraft_ids: array(token, 5000),
  /** The plan revisions that booked the hit passes (api-ops fecd8245): K2 repairs from these. */
  // bound: at most one plan per reservation, so 2,000 (apps/cadence_contacts/lib/cadence/contacts/station_impact.ex:15)
  plans: array(object({ id: token, version: nullable(integer) }), 2000),
  /** Bookings at the station in the window that already ended canceled / rejected / failed. */
  lost: object({
    count: integer,
    // bound: the same 2,000 reservations as above (apps/cadence_contacts/lib/cadence/contacts/station_impact.ex:15)
    reservation_ids: array(token, 5000),
    // bound: one id per reservation, at most 2,000 (apps/cadence_contacts/lib/cadence/contacts/station_impact.ex:15)
    spacecraft_ids: array(token, 5000),
    // bound: at most one plan per reservation, so 2,000 (apps/cadence_contacts/lib/cadence/contacts/station_impact.ex:15)
    plans: array(object({ id: token, version: nullable(integer) }), 2000),
  }),
  truncated: boolean,
});
export type StationAvailability = Decoded<typeof availabilityReader>;
export type StationWindow = Decoded<typeof window>;
export type StationImpact = Decoded<typeof impactReader>;

/** The window K2 re-plans around: the active outage/maintenance one, else the next upcoming. */
export function outageWindow(a: StationAvailability, now: Date): StationWindow | null {
  const open = a.windows.filter((w) => w.cleared_at === null && w.kind !== "degraded");
  const active = open.find(
    (w) =>
      Date.parse(w.from) <= now.getTime() && (w.to === null || Date.parse(w.to) > now.getTime()),
  );
  return (
    active ??
    open
      .sort((x, y) => Date.parse(x.from) - Date.parse(y.from))
      .find((w) => Date.parse(w.from) > now.getTime()) ??
    null
  );
}

export function stationTag(
  state: StationAvailability["status"]["state"],
  upcoming = false,
): Readonly<{ state: OpState; label: string }> {
  switch (state) {
    case "down":
      return { state: "crit", label: "Down" };
    case "degraded":
      return { state: "caution", label: "Degraded" };
    case "up":
      // S7: "up" means nothing is reported, not live telemetry (say so). With an upcoming
      // window it's "up now" (qa: "nothing reported" beside a listed outage read as a contradiction).
      return { state: "neutral", label: upcoming ? "Up now" : "Nothing reported" };
  }
}

export function sourceText(w: StationWindow): string {
  const who =
    w.source === "operator"
      ? (w.reported_by?.name ?? "an operator")
      : w.source === "provider"
        ? "the provider"
        : "the simulator";
  return `Reported by ${who}`;
}

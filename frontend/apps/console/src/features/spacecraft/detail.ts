import { isKnown } from "@/api";
import type { ApKeyValueItem } from "@/ui";
import type { ApCheckRow as CheckRow } from "@/ui";
import { heardLabel, orbitLabel } from "./format.ts";
import { type SpacecraftDetail, directions, readinessKeys, checkStatuses } from "./api/index.ts";
export type CheckStatus = (typeof checkStatuses)[number];
export type Direction = (typeof directions)[number];
export type RoutingRule = SpacecraftDetail["routing_rules"][number];
export type ReadinessCheck = SpacecraftDetail["readiness"]["checks"][number];
export type ManagedSourceEndpoint = SpacecraftDetail["managed_source_endpoint"];

export function directionLabel(direction: Direction): string {
  switch (direction) {
    case "inbound":
      return "Downlink";
    case "outbound":
      return "Uplink";
    case "bidirectional":
      return "Both";
  }
}

export function identityFacts(detail: SpacecraftDetail, now: Date): readonly ApKeyValueItem[] {
  const sc = detail.spacecraft;
  return [
    {
      key: "scid",
      label: "SCID",
      value: sc.scid === null ? "Not set" : String(sc.scid),
      mono: true,
    },
    {
      key: "norad",
      label: "NORAD id",
      value: sc.norad_id === null ? "Not set" : String(sc.norad_id),
      mono: true,
    },
    {
      key: "orbit",
      label: "Orbit",
      value: orbitLabel(sc.plane, sc.slot) ?? "Not set",
      mono: sc.plane !== null,
    },
    {
      key: "heard",
      label: "Last heard",
      value:
        sc.last_received_at !== null
          ? heardLabel(sc.last_received_at, now)
          : detail.telemetry === "degraded"
            ? "Not known right now"
            : "Awaiting first AOS",
      mono: sc.last_received_at !== null,
    },
  ];
}

const checkLabels: Readonly<Record<(typeof readinessKeys)[number], string>> = {
  identity: "Identity",
  profile: "Profile",
  routing: "Routing",
  telemetry: "Telemetry",
};

/** Server checks as check rows: the title is the sentence, the body its detail. */
export function checkRows(checks: readonly ReadinessCheck[]): readonly CheckRow[] {
  return checks.map((check) => {
    const verdict = ((): Pick<CheckRow, "state" | "verdict"> => {
      switch (check.status) {
        case "ready":
          return { state: "nominal", verdict: "Pass" };
        case "blocker":
          return { state: "crit", verdict: "Blocker" };
        case "caution":
          return { state: "caution", verdict: "Caution" };
        case "not_set_up":
          return { state: "off", verdict: "Not set up" };
      }
    })();
    return {
      key: isKnown(check.key) ? check.key : check.key.unrecognized,
      label: isKnown(check.key) ? checkLabels[check.key] : check.key.unrecognized,
      sentence: check.title,
      detail: check.body,
      ...verdict,
    };
  });
}

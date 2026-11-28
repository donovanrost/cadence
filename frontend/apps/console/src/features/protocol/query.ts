import type { LocationQuery } from "vue-router";
import { spacecraftIdParam, type SpacecraftId } from "@/api/index.ts";
import { anomalyKinds, type AnomalyKind } from "./api.ts";

/**
 * Telemetry › Protocol's filters live in the URL (console's note on #1211): `?kind=` (comma
 * keys), `?spacecraft=` (id) and `?window=` (24h, the read's default, up to 31 days).
 */
export const windows = ["24h", "7d", "31d"] as const;
export type ProtocolWindow = (typeof windows)[number];
const WINDOW_MS: Readonly<Record<ProtocolWindow, number>> = {
  "24h": 86_400_000,
  "7d": 7 * 86_400_000,
  "31d": 31 * 86_400_000,
};
export const WINDOW_WORDS: Readonly<Record<ProtocolWindow, string>> = {
  "24h": "Last 24 hours",
  "7d": "Last 7 days",
  "31d": "Last 31 days",
};

export type ProtocolQuery = Readonly<{
  kinds: readonly AnomalyKind[];
  spacecraftId: SpacecraftId | null;
  window: ProtocolWindow;
}>;

const text = (v: LocationQuery[string] | undefined): string | null =>
  typeof v === "string" && v !== "" ? v : null;

export function parseProtocolQuery(q: LocationQuery): ProtocolQuery {
  const kinds = new Set((text(q.kind) ?? "").split(","));
  const w = text(q.window);
  return {
    // In the vocabulary's order; an unknown key drops.
    kinds: anomalyKinds.filter((k) => kinds.has(k)),
    spacecraftId: spacecraftIdParam(text(q.spacecraft) ?? undefined),
    window: windows.find((x) => x === w) ?? "24h",
  };
}

/** The window's start, ISO-8601, from `now`; its end is now (the read's own default). */
export const windowFrom = (w: ProtocolWindow, now: number): string =>
  new Date(now - WINDOW_MS[w]).toISOString();

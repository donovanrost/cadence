import { describe, expect, it } from "vite-plus/test";
import { decode, decoders } from "@/api";
import { availabilityReader, impactReader } from "./station.ts";

// QA-2416 (R127): a station's windows over a month, and the plans behind a month of bookings, can
// pass the old caps; the first thins out, the second is bounded by the server's 2,000 reservations.
const many = <T>(n: number, make: (i: number) => T) => Array.from({ length: n }, (_, i) => make(i));
const window = (i: number) => ({
  id: `w${i}`,
  ground_station_id: "gs1",
  kind: "outage",
  from: "2026-11-10T00:00:00Z",
  to: null,
  eta: null,
  source: "operator",
  reported_by: null,
  reason: null,
  cleared_at: null,
});
const status = (windows: unknown[]) => ({
  ground_station_id: "gs1",
  state: "up",
  since: null,
  eta: null,
  source: null,
  basis: null,
  windows,
});

describe("station readers past their old caps", () => {
  it("reads the first windows of a station and counts the rest", () => {
    const r = decode(availabilityReader, {
      status: status(many(203, window)),
      from: "2026-11-10T00:00:00Z",
      to: "2026-12-10T00:00:00Z",
      windows: many(503, window),
    });
    if (!r.ok) throw r.error;
    expect(r.value.windows).toHaveLength(500);
    expect(decoders.omittedOf(r.value.windows)).toBe(3);
    expect(r.value.status.windows).toHaveLength(200);
    expect(decoders.omittedOf(r.value.status.windows)).toBe(3);
  });

  it("reads every plan behind up to 2,000 bookings", () => {
    const plans = many(1_500, (i) => ({ id: `p${i}`, version: 1 }));
    const r = decode(impactReader, {
      ground_station_id: "gs1",
      from: "2026-11-10T00:00:00Z",
      to: "2026-11-17T00:00:00Z",
      passes_hit: 1_500,
      spacecraft_count: 1,
      reservation_ids: many(1_500, (i) => `r${i}`),
      spacecraft_ids: ["sc1"],
      plans,
      lost: { count: 0, reservation_ids: [], spacecraft_ids: [], plans: [] },
      truncated: false,
    });
    if (!r.ok) throw r.error;
    expect(r.value.plans).toHaveLength(1_500);
  });
});

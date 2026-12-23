import { describe, expect, it } from "vite-plus/test";
import { decoders as d } from "@/api";
import { availabilityReader } from "./api/availability.ts";
import { supersededReader } from "./api/plans.ts";
import { planHistoryReader } from "./plan-history.ts";
import { startEstimateReader } from "./start-limit.ts";

/** QA-2416 (R127): lists that grow with the fleet or with history thin past their cap, never fail. */

const rep = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));
const at = "2026-12-18T09:00:00Z";

describe("station availability", () => {
  const window = (i: number) => ({
    id: `w-${i}`,
    ground_station_id: "gs-1",
    kind: "outage",
    from: at,
    to: null,
    eta: null,
    source: "provider",
    reported_at: null,
    reason: null,
    cleared_at: null,
  });
  const station = (windows: unknown[]) => ({
    ground_station_id: "gs-1",
    state: "up",
    since: null,
    eta: null,
    basis: null,
    windows,
  });
  it("reads the first 500 stations and counts the rest", () => {
    const read = availabilityReader({ at, stations: rep(503, () => station([])) });
    expect(read.stations).toHaveLength(500);
    expect(d.omittedOf(read.stations)).toBe(3);
  });
  it("reads the first 500 windows of a station and counts the rest", () => {
    const read = availabilityReader({ at, stations: [station(rep(502, window))] });
    const windows = read.stations[0]?.windows ?? [];
    expect(windows).toHaveLength(500);
    expect(d.omittedOf(windows)).toBe(2);
  });
});

describe("a superseded plan's changes", () => {
  it("reads the first 500 and counts the rest", () => {
    const read = supersededReader({
      at,
      by: null,
      reason: "template_changed",
      changes: rep(502, (i) => ({
        kind: "template",
        id: `t-${i}`,
        name: null,
        from_version: 1,
        to_version: 2,
      })),
    });
    expect(read?.changes).toHaveLength(500);
    expect(d.omittedOf(read?.changes ?? [])).toBe(2);
  });
});

describe("plan history decisions", () => {
  const decision = (acks: unknown[], exceptions: unknown[]) => ({
    kind: "approved",
    version: 1,
    round: 1,
    actor: null,
    at,
    text: null,
    unchanged: null,
    acknowledgements: acks,
    exceptions,
    automation_grant_id: null,
  });
  const history = (decisions: unknown[]) => ({
    plan_id: "p",
    latest_version: 1,
    versions: [],
    decisions,
    truncated: false,
  });
  it("reads the first 2000 acknowledgements and exceptions of a decision", () => {
    const row = (i: number) => ({ requirement_id: `r-${i}`, requirement_version: 1, reason: "ok" });
    const read = planHistoryReader(history([decision(rep(2_003, row), rep(2_004, row))]));
    const first = read.decisions[0];
    expect(first?.acknowledgements).toHaveLength(2_000);
    expect(d.omittedOf(first?.acknowledgements ?? [])).toBe(3);
    expect(first?.exceptions).toHaveLength(2_000);
    expect(d.omittedOf(first?.exceptions ?? [])).toBe(4);
  });
});

describe("the start estimate's capped templates", () => {
  it("reads the first 500 and counts the rest", () => {
    const read = startEstimateReader({
      count: 1,
      limit: 50_000,
      capped: rep(503, (i) => ({
        template: { id: `t-${i}`, name: `T${i}` },
        limit: 10,
        last_at: at,
      })),
    });
    expect(read.capped).toHaveLength(500);
    expect(d.omittedOf(read.capped ?? [])).toBe(3);
  });
});

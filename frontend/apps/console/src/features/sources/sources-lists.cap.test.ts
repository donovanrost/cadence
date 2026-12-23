import { describe, expect, it } from "vite-plus/test";
import { decoders as d } from "@/api";
import { missionBindingsReader, sourceListReader } from "./api/index.ts";
import { sourceDetailReader } from "./api/writes.ts";

/** QA-2416 (R127): sources and bindings grow with what a mission connects; past their cap they thin. */

const rep = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));
const source = (i: number) => ({
  id: `s-${i}`,
  display_name: `Source ${i}`,
  kind: "byo_tsdb",
  owner: "customer",
  health: null,
  last_received_at: null,
  expected_interval_s: null,
  stale: null,
  credentials: null,
});
const binding = (i: number) => ({
  id: `b-${i}`,
  logical_source: "flight",
  data_source_id: "s-1",
  status: "active",
});

describe("data sources past their caps", () => {
  it("reads the first 1000 sources and counts the rest", () => {
    const read = sourceListReader({ sources: rep(1_003, source) });
    expect(read.sources).toHaveLength(1_000);
    expect(d.omittedOf(read.sources)).toBe(3);
  });
  it("reads the first 500 mission bindings and counts the rest", () => {
    const read = missionBindingsReader({
      bindings: rep(503, (i) => ({
        id: `b-${i}`,
        logical_source: "flight",
        realm: "flight",
        data_source: { id: "s-1", display_name: "Flight store" },
        status: "active",
        shared: false,
      })),
    });
    expect(read.bindings).toHaveLength(500);
    expect(d.omittedOf(read.bindings)).toBe(3);
  });
  it("reads the first 200 bindings of one source and counts the rest", () => {
    const read = sourceDetailReader({ source: source(1), bindings: rep(203, binding), runs: [] });
    expect(read.bindings).toHaveLength(200);
    expect(d.omittedOf(read.bindings)).toBe(3);
  });
});

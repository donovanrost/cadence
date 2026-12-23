import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode, missionId } from "@/api/index.ts";
import { fetchFleetLayout, fleetEnvelope } from "./api.ts";
import { fakeServer, fleetOf, layoutOf, spacecraftRow } from "./fixtures.test-support.ts";
import { fleetPushReader } from "./live.ts";
import * as d from "@/api/decode.ts";

const omittedOf = d.omittedOf;

/** QA-2416 (R127): lists that grow with the fleet degrade past the reader's cap; the read stays whole. */
afterEach(() => vi.unstubAllGlobals());
const OVER = 20_000 + 5;
const rows = (n: number) => Array.from({ length: n }, (_, i) => layoutOf(spacecraftRow(i + 1)));
const envelope = (() => {
  const { spacecraft: _rows, ...rest } = fleetOf([spacecraftRow(1)]);
  return rest;
})();

describe("fleet readers past their caps", () => {
  it("reads the first 20,000 layout rows of a push and counts the rest", () => {
    const body = { ...envelope, seq: 1, full: true, heard: {}, removed: [], layout: rows(OVER) };
    const read = decode(fleetPushReader, body);
    expect(read.ok ? "" : read.error.message).toBe("");
    if (!read.ok) return;
    expect(read.value.layout).toHaveLength(20_000);
    expect(omittedOf(read.value.layout)).toBe(5);
  });

  it("reads the first 20,000 removed ids of a push and counts the rest", () => {
    const removed = Array.from({ length: OVER }, (_, i) => `spacecraft-gone-${i}`);
    const body = { ...envelope, seq: 2, full: false, heard: {}, removed, layout: [] };
    const read = decode(fleetPushReader, body);
    expect(read.ok ? "" : read.error.message).toBe("");
    if (!read.ok) return;
    expect(read.value.removed).toHaveLength(20_000);
    expect(omittedOf(read.value.removed)).toBe(5);
  });

  it("reads the first 10,000 planes of the envelope and counts the rest", () => {
    const planes = Array.from({ length: 10_005 }, (_, i) => i + 1);
    const read = decode(d.object(fleetEnvelope), { ...envelope, planes });
    expect(read.ok ? "" : read.error.message).toBe("");
    if (!read.ok) return;
    expect(read.value.planes).toHaveLength(10_000);
    expect(omittedOf(read.value.planes)).toBe(5);
  });

  it("reads a layout of more than 20,000 rows", async () => {
    const server = fakeServer({
      "/fleet/layout": { data: { observed_at: "2026-11-08T02:41:17Z", rows: rows(OVER) } },
    });
    vi.stubGlobal("fetch", server.stub);
    const result = await fetchFleetLayout(missionId("m-1"));
    expect(result.ok ? "" : JSON.stringify(result.error)).toBe("");
    if (!result.ok) return;
    expect(result.value.rows).toHaveLength(20_000);
    expect(omittedOf(result.value.rows)).toBe(5);
  });
});

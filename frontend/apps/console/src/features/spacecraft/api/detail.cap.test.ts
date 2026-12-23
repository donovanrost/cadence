import { describe, expect, it } from "vite-plus/test";
import { decoders as d } from "@/api";
import { detailReader } from "./detail.ts";

/** QA-2416 (R127): a craft's routing rules grow with its profile and extra routes; past the cap they thin. */
const rule = (i: number) => ({
  id: `r-${i}`,
  name: `Rule ${i}`,
  purpose: null,
  direction: "inbound",
  role: "primary",
  enabled: true,
  active: true,
  transport: { id: "t-1", name: "Svalbard X-band" },
});
const body = (rules: unknown[]) => ({
  spacecraft: {
    id: "sc-1",
    name: "EARENDIL-312",
    scid: 312,
    norad_id: null,
    plane: null,
    slot: null,
    last_received_at: null,
  },
  profile: null,
  managed_source_endpoint: { id: "spacecraft_runtime:sc-1", exists: true, source_ref: null },
  configuration: null,
  routing_rules: rules,
  telemetry: "ok",
  readiness: { ready: true, checks: [] },
});

describe("spacecraft detail routing rules past their cap", () => {
  it("reads the first 1000 and counts the rest", () => {
    const read = detailReader(body(Array.from({ length: 1_003 }, (_, i) => rule(i))));
    expect(read.routing_rules).toHaveLength(1_000);
    expect(d.omittedOf(read.routing_rules)).toBe(3);
  });
});

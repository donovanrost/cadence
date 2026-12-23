import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decoders, missionId } from "@/api/index.ts";
import { fetchAnomalySummary } from "./api.ts";

// QA-2416 (R127): findings are grouped by (kind, cause), and the causes are an open set, so a
// window with more than 500 groups is read to the first 500 and says so.
afterEach(() => vi.unstubAllGlobals());

describe("the findings summary past its cap", () => {
  it("reads the first 500 groups and counts the rest", async () => {
    const group = (i: number) => ({
      kind: "relay_origin_unavailable",
      cause: `cause_${i}`,
      anomalies: 1,
      spacecraft_count: 1,
      spacecraft: [],
      source_endpoints: [],
      first_seen: "2026-11-28T19:05:00Z",
      last_seen: "2026-11-28T19:42:00Z",
    });
    const body = {
      data: {
        from: "2026-11-27T19:00:00Z",
        to: "2026-11-28T19:00:00Z",
        groups: Array.from({ length: 503 }, (_, i) => group(i)),
      },
    };
    vi.stubGlobal("fetch", () => Promise.resolve(new Response(JSON.stringify(body))));
    const s = await fetchAnomalySummary({ missionId: missionId("m-1"), from: null, to: null });
    if (!s.ok) throw new Error(s.error.kind);
    expect(s.value.groups).toHaveLength(500);
    expect(decoders.omittedOf(s.value.groups)).toBe(3);
  });
});

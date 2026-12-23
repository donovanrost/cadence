import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { organizationId } from "@/api/index.ts";
import { fetchMissionSummaries } from "./api.ts";

/** QA-2416 (R127): an organization with more than 1,000 missions still lists them; the extra summaries are counted. */
afterEach(() => vi.unstubAllGlobals());

describe("GET /organizations/:id/missions past its cap", () => {
  it("keeps the first 1,000 summaries and says how many were left out", async () => {
    const missions = Array.from({ length: 1_004 }, (_, i) => ({
      id: `m-${i}`,
      slug: `m-${i}`,
      name: `Mission ${i}`,
      spacecraft_count: i,
      worst_state: null,
    }));
    vi.stubGlobal("fetch", () => Promise.resolve(Response.json({ data: { missions } })));
    const r = await fetchMissionSummaries(organizationId("o-1"), new AbortController().signal);
    expect(r.ok ? "" : JSON.stringify(r.error)).toBe("");
    if (!r.ok) return;
    expect(r.value.byId.size).toBe(1_000);
    expect(r.value.omitted).toBe(4);
  });
});

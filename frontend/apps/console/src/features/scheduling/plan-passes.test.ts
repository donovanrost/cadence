import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId, decode } from "@/api";
import { station } from "./fixtures.ts";
import { withAllPasses, type PlanPass } from "./api/plan-detail.ts";

const mission = (() => {
  const read = decode(missionId, "mission_1");
  if (!read.ok) throw new Error("bad mission id");
  return read.value;
})();

const wire = (id: string) => ({
  snapshot_id: id,
  spacecraft_id: "sc-1",
  station: { ref: "KIR", id: "gs-kir", code: "KIR", name: "Kiruna" },
  starts_at: "2026-12-18T09:00:00Z",
  ends_at: "2026-12-18T09:10:00Z",
  synthetic: false,
  locked: false,
  expires_at: null,
});

function stub(pages: Record<string, readonly string[]>, total: number) {
  const urls: string[] = [];
  vi.stubGlobal("fetch", (url: string) => {
    urls.push(url);
    const offset = Number(new URL(url, "http://x").searchParams.get("offset"));
    const ids = pages[String(offset)] ?? [];
    const body = { data: { passes: ids.map(wire), passes_page: { total, offset, limit: 2 } } };
    return Promise.resolve(new Response(JSON.stringify(body), { status: 200 }));
  });
  return urls;
}

const first = (ids: readonly string[], total: number) => {
  const passes: PlanPass[] = ids.map((id) => ({
    snapshot_id: id,
    spacecraft_id: "sc-1",
    station: station({ ref: "KIR", id: "gs-kir", code: "KIR", name: "Kiruna" }),
    starts_at: "2026-12-18T09:00:00Z",
    ends_at: "2026-12-18T09:10:00Z",
    synthetic: false,
    locked: false,
    expires_at: null,
    booking: null,
    listener_overlap: undefined,
  }));
  return { passes, passes_page: { total, offset: 0, limit: 2 } };
};

afterEach(() => vi.unstubAllGlobals());

describe("withAllPasses", () => {
  it("reads the pages after the first, in order, until the total is reached", async () => {
    const urls = stub({ "2": ["c", "d"], "502": ["e"] }, 503);
    const result = await withAllPasses(mission, "plan_1", null, first(["a", "b"], 503));
    expect(result.ok && result.value.passes.map((p) => p.snapshot_id)).toEqual([
      "a",
      "b",
      "c",
      "d",
      "e",
    ]);
    expect(urls).toHaveLength(2);
    expect(urls[0]).toContain("/contact-plans/plan_1/passes?offset=2&limit=500");
  });

  it("asks for nothing more when the first page holds the plan, and keeps the version", async () => {
    const urls = stub({}, 2);
    const whole = await withAllPasses(mission, "plan_1", 3, first(["a", "b"], 2));
    expect(whole.ok && whole.value.passes).toHaveLength(2);
    expect(urls).toHaveLength(0);

    const more = stub({ "2": ["c"] }, 3);
    await withAllPasses(mission, "plan_1", 3, first(["a", "b"], 3));
    expect(more[0]).toContain("&version=3");
  });

  it("fails the read when a page fails, never returning a plan with passes missing", async () => {
    vi.stubGlobal("fetch", () => Promise.resolve(new Response("{}", { status: 500 })));
    const result = await withAllPasses(mission, "plan_1", null, first(["a", "b"], 5));
    expect(result.ok).toBe(false);
  });

  it("adds nothing for an empty page rather than asking forever", async () => {
    stub({}, 9);
    const result = await withAllPasses(mission, "plan_1", null, first(["a", "b"], 9));
    expect(result.ok && result.value.passes).toHaveLength(2);
  });

  it("reads the remaining pages together: serial depth is one batch, not the page count", async () => {
    let live = 0;
    let depth = 0;
    let calls = 0;
    vi.stubGlobal("fetch", async (url: string) => {
      calls += 1;
      live += 1;
      depth = Math.max(depth, live);
      await Promise.resolve();
      live -= 1;
      const offset = Number(new URL(url, "http://x").searchParams.get("offset"));
      const body = {
        data: { passes: [wire(`p${offset}`)], passes_page: { total: 2502, offset, limit: 500 } },
      };
      return new Response(JSON.stringify(body), { status: 200 });
    });
    const result = await withAllPasses(mission, "plan_1", null, first(["a", "b"], 2502));
    // 2 + 4 more pages at offsets 2, 502, 1002, 1502, 2002, in order.
    expect(calls).toBe(5);
    expect(depth).toBe(5);
    expect(result.ok && result.value.passes.map((p) => p.snapshot_id)).toEqual([
      "a",
      "b",
      "p2",
      "p502",
      "p1002",
      "p1502",
      "p2002",
    ]);
  });
});

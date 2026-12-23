import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId } from "@/api/index.ts";
import { fetchPasses, MAX_PASS_PAGES, MAX_PASS_SLICES } from "./api/index.ts";

const pass = (id: string, o: Record<string, unknown> = {}) => ({
  id,
  kind: "contact",
  state: "confirmed",
  pass_phase: "scheduled",
  delivery_state: "pending",
  spacecraft_id: "spacecraft-earendil-003",
  spacecraft: { id: "spacecraft-earendil-003", name: "EARENDIL-003", scid: 3 },
  station: { ref: "brs", id: null, code: "BRS", name: "Brisbane" },
  antenna: null,
  starts_at: "2026-11-17T14:00:00Z",
  ends_at: "2026-11-17T14:10:00Z",
  uplink_capable: true,
  source: { provider: "p-1", provider_name: "Northlight", synthetic: false },
  max_elevation_deg: null,
  elevation_source: null,
  predicted_pass_id: null,
  plan: null,
  attention: null,
  ...o,
});
const counts = {
  total: 4,
  booked: 1100,
  hand_started: 3,
  in_contact: 41,
  upcoming: 900,
  synthetic: 0,
};
const page = (ids: readonly string[], next: string | null, extra: unknown[] = []) =>
  new Response(
    JSON.stringify({
      data: {
        from: "2026-11-17T00:00:00Z",
        to: "2026-11-18T00:00:00Z",
        counts,
        passes: [...ids.map((id) => pass(id)), ...extra],
      },
      meta: { next_cursor: next },
    }),
  );
const window = { from: new Date("2026-11-17T00:00:00Z"), to: new Date("2026-11-18T00:00:00Z") };

beforeEach(() => vi.spyOn(console, "warn").mockImplementation(() => {}));
afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

/** #793: GET /passes pages are walked to the end; no window is ever shown cut short. */
describe("fetchPasses walks every page of the window", () => {
  it("follows the cursor with the same window and filters, and keeps the whole-window counts", async () => {
    const urls: URL[] = [];
    const replies = [
      page(["a", "b"], "c1"),
      page(["c"], "c2", [pass("bad", { state: 7 })]),
      page(["d"], null),
    ];
    vi.stubGlobal("fetch", (url: string) => {
      urls.push(new URL(url, "http://x"));
      return Promise.resolve(replies.shift() ?? new Response("{}", { status: 500 }));
    });
    const r = await fetchPasses(missionId("m-1"), { ...window, station: "BRS" });
    expect(r.ok && r.value.passes.map((p) => p.id)).toEqual(["a", "b", "c", "d"]);
    expect(r.ok && r.value.unshown).toEqual([{ kind: ["contact"], id: "bad" }]);
    expect(r.ok && r.value.counts).toEqual(counts);
    expect(urls.map((u) => u.searchParams.get("cursor"))).toEqual([null, "c1", "c2"]);
    for (const u of urls) {
      expect(u.searchParams.get("from")).toBe("2026-11-17T00:00:00.000Z");
      expect(u.searchParams.get("to")).toBe("2026-11-18T00:00:00.000Z");
      expect(u.searchParams.get("station")).toBe("BRS");
      expect(u.searchParams.get("limit")).toBe("500");
    }
  });

  it("fails the whole read when a later page fails, never showing a partial window", async () => {
    const replies = [page(["a"], "c1"), new Response("{}", { status: 503 })];
    vi.stubGlobal("fetch", () => Promise.resolve(replies.shift() ?? new Response("{}")));
    const r = await fetchPasses(missionId("m-1"), window);
    expect(r.ok).toBe(false);
  });

  it("fails, rather than looping, when the cursor never ends (console-eng on #906)", async () => {
    let calls = 0;
    vi.stubGlobal("fetch", () => {
      calls += 1;
      return Promise.resolve(page([`p${calls}`], `c${calls}`));
    });
    const r = await fetchPasses(missionId("m-1"), window);
    expect(r.ok).toBe(false);
    expect(!r.ok && r.error.kind).toBe("malformed");
    expect(calls).toBe(MAX_PASS_PAGES);
  });

  /** QA-2406 / DEC-R52-1: a window of many pages is read in parallel slices, not page by page. */
  it("cuts a long window into parallel slices: bounded requests and serial depth, each pass once", async () => {
    const total = 5 * 500;
    let live = 0;
    let depth = 0;
    const urls: URL[] = [];
    vi.stubGlobal("fetch", async (url: string) => {
      const u = new URL(url, "http://x");
      urls.push(u);
      const from = Date.parse(u.searchParams.get("from") ?? "");
      live += 1;
      depth = Math.max(depth, live);
      await Promise.resolve();
      live -= 1;
      const first = u.searchParams.get("cursor") === null && urls.length === 1;
      // The first page: 500 passes; each slice: 100 passes, one of them spanning the cut.
      const ids = first
        ? Array.from({ length: 500 }, (_, i) => `h${i}`)
        : [`span-${from}`, ...Array.from({ length: 99 }, (_, i) => `s${from}-${i}`)];
      const rowsOut = ids.map((id) => pass(id, { starts_at: "2026-11-17T06:00:00Z" }));
      const next = first ? "c1" : null;
      return new Response(
        JSON.stringify({
          data: {
            from: "2026-11-17T00:00:00Z",
            to: "2026-11-18T00:00:00Z",
            counts: { ...counts, total },
            passes: rowsOut,
          },
          meta: { next_cursor: next },
        }),
      );
    });
    const r = await fetchPasses(missionId("m-1"), window);
    expect(r.ok).toBe(true);
    // 1 first page + one request per slice (each slice here fits one page).
    expect(urls.length).toBeLessThanOrEqual(1 + MAX_PASS_SLICES);
    expect(urls.length).toBe(1 + 4);
    expect(urls.slice(1).every((u) => u.searchParams.get("cursor") === null)).toBe(true);
    expect(depth).toBeGreaterThan(1);
    const ids = r.ok ? r.value.passes.map((p) => p.id) : [];
    expect(new Set(ids).size).toBe(ids.length);
    expect(r.ok && r.value.counts.total).toBe(total);
  });
});

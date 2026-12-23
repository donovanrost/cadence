import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, nextTick, ref, type Ref } from "vue";
import { missionId } from "@/api/index.ts";
import { fakeServer, fleetOf, layoutOf, pageBody, spacecraftRow } from "./fixtures.test-support.ts";
import type { FleetPush } from "./live.ts";
import { FLEET_REFETCH_GAP_MS, useFleetRoster } from "./useFleetRoster.ts";

type Handlers = { onEvent: (payload: unknown) => void };
const hooks = vi.hoisted(() => ({ handlers: null as null | Handlers }));
vi.mock("@/live/index.ts", async () => {
  const { ref: vueRef } = await import("vue");
  const connection = vueRef("live");
  return {
    useConnection: () => connection,
    useChannelSubscription: () => ({ resubscribe: () => undefined }),
    useMissionInvalidation: () => undefined,
    useChannelEvent: (_t: unknown, _e: unknown, _r: unknown, handlers: Handlers) => {
      hooks.handlers = handlers;
    },
  };
});

const all = Array.from({ length: 120 }, (_, i) => spacecraftRow(i + 1));
function server() {
  return fakeServer({
    "/fleet": (url: URL) => {
      const from = Number(url.searchParams.get("cursor") ?? "0");
      const limit = Number(url.searchParams.get("limit"));
      const states = url.searchParams.get("state")?.split(",");
      const kept = all.filter((sc) => states === undefined || states.includes(sc.state));
      const page = kept.slice(from, from + limit);
      const next = from + limit < kept.length ? String(from + limit) : null;
      return { data: pageBody(page, kept.length), meta: { next_cursor: next } };
    },
    "/fleet/layout": { data: { observed_at: "2026-11-08T02:41:17Z", rows: all.map(layoutOf) } },
  });
}
const flush = async () => {
  for (let i = 0; i < 40; i++) await Promise.resolve();
  await nextTick();
};
const push = (over: Partial<FleetPush> = {}): FleetPush => {
  const { spacecraft: _rows, ...envelope } = fleetOf(all);
  return { ...envelope, seq: 2, full: false, layout: [], heard: {}, removed: [], ...over };
};

let scope: ReturnType<typeof effectScope>;
beforeEach(() => {
  vi.useFakeTimers();
  vi.setSystemTime(new Date("2026-12-18T12:00:00Z"));
  scope = effectScope();
  hooks.handlers = null;
});
afterEach(() => {
  scope.stop();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function mount(options: Parameters<typeof useFleetRoster>[1]) {
  const roster = scope.run(() =>
    useFleetRoster(ref(missionId("m-1")) as Ref<ReturnType<typeof missionId>>, options),
  );
  if (!roster) throw new Error("no scope");
  return roster;
}
const rowsOf = (roster: ReturnType<typeof mount>) =>
  roster.state.value.status === "ready" ? roster.state.value.value.spacecraft : [];

describe("useFleetRoster (R50c)", () => {
  it("reads the first page and the layout together, and no other fleet read", async () => {
    const s = server();
    vi.stubGlobal("fetch", s.stub);
    const roster = mount({ pageSize: 10, layout: true });
    await flush();
    expect(s.asked.map((u) => String(u.pathname.split("/missions/m-1")[1]) + u.search)).toEqual(
      expect.arrayContaining(["/fleet?limit=10", "/fleet/layout"]),
    );
    expect(s.asked).toHaveLength(2);
    expect(rowsOf(roster)).toHaveLength(10);
    expect(roster.layout.value.status === "ready" && roster.layout.value.value.rows).toHaveLength(
      120,
    );
  });

  it("does not read the layout unless the screen asks for it", async () => {
    const s = server();
    vi.stubGlobal("fetch", s.stub);
    mount({ pageSize: 10 });
    await flush();
    expect(s.asked.map((u) => u.pathname)).toEqual([expect.stringMatching(/\/fleet$/)]);
  });

  it("Load more reads the next page by cursor and shows it under the rows held", async () => {
    const s = server();
    vi.stubGlobal("fetch", s.stub);
    const roster = mount({ pageSize: 50 });
    await flush();
    expect(rowsOf(roster)).toHaveLength(50);
    roster.loadMore();
    await flush();
    expect(rowsOf(roster)).toHaveLength(100);
    expect(s.asked.at(-1)?.searchParams.get("cursor")).toBe("50");
    expect(new Set(rowsOf(roster).map((r) => r.id)).size).toBe(100);
  });

  it("a push patches the layout by id at once, and a state that moved reads the page again, once, throttled", async () => {
    const s = server();
    vi.stubGlobal("fetch", s.stub);
    const roster = mount({ pageSize: 10, layout: true });
    await flush();
    const before = s.asked.length;
    const critical = layoutOf(spacecraftRow(7, { state: "critical" }));
    hooks.handlers?.onEvent(push({ seq: 1, full: true, layout: all.map(layoutOf) }));
    hooks.handlers?.onEvent(push({ seq: 2, layout: [critical] }));
    hooks.handlers?.onEvent(push({ seq: 3, layout: [{ ...critical, scid: critical.scid }] }));
    const layout = roster.layout.value;
    expect(layout.status === "ready" && layout.value.rows.find((r) => r.scid === 7)?.state).toBe(
      "critical",
    );
    // The patch cost no request; the page read waits for the gap, then comes once.
    await vi.advanceTimersByTimeAsync(FLEET_REFETCH_GAP_MS + 10);
    await flush();
    const pageReads = s.asked.slice(before).filter((u) => u.pathname.endsWith("/fleet"));
    expect(pageReads).toHaveLength(1);
  });

  it("a heartbeat or a receipt alone patches in place and reads nothing", async () => {
    const s = server();
    vi.stubGlobal("fetch", s.stub);
    const roster = mount({ pageSize: 10 });
    await flush();
    const before = s.asked.length;
    hooks.handlers?.onEvent(push({ seq: 1, full: true }));
    hooks.handlers?.onEvent(
      push({ seq: 2, heard: { "spacecraft-earendil-001": "2026-11-08T02:42:00Z" } }),
    );
    await vi.advanceTimersByTimeAsync(FLEET_REFETCH_GAP_MS * 3);
    await flush();
    expect(s.asked.length).toBe(before);
    expect(rowsOf(roster)[0]?.last_received_at).toBe("2026-11-08T02:42:00Z");
  });

  it("remembers the receipts the pushes carry, for a hover, without touching the layout rows (R66)", async () => {
    const s = server();
    vi.stubGlobal("fetch", s.stub);
    const roster = mount({ pageSize: 10, layout: true });
    await flush();
    const id = spacecraftRow(1).id;
    expect(roster.heardAt(id)).toBeNull();
    hooks.handlers?.onEvent(push({ seq: 1, full: true, layout: all.map(layoutOf) }));
    const rows = roster.layout.value.status === "ready" ? roster.layout.value.value.rows : null;
    expect(roster.heardAt(id)).toBe("2026-11-08T02:41:15Z");
    hooks.handlers?.onEvent(push({ seq: 2, heard: { [id]: "2026-11-08T02:42:00Z" } }));
    expect(roster.heardAt(id)).toBe("2026-11-08T02:42:00Z");
    // The receipt moved a hover's clock, not the rows the matrix is drawn from.
    const after = roster.layout.value.status === "ready" ? roster.layout.value.value.rows : null;
    expect(after).toBe(rows);
  });

  it("a changed filter starts again at the first page", async () => {
    const s = server();
    vi.stubGlobal("fetch", s.stub);
    const query = ref<{ states: readonly ("critical" | "nominal")[] }>({ states: [] });
    const roster = mount({ pageSize: 50, query });
    await flush();
    roster.loadMore();
    await flush();
    query.value = { states: ["nominal"] };
    await flush();
    const last = s.asked.at(-1);
    expect(last?.searchParams.get("state")).toBe("nominal");
    expect(last?.searchParams.get("cursor")).toBeNull();
  });
});

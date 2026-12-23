import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, ref } from "vue";
import { missionId, pointId, scid, spacecraftId } from "@/api/index.ts";
import type { SpacecraftLocator } from "@/api/index.ts";
import type { InvalidateHint } from "@/live/invalidateHint.ts";
import { useOpsCounts } from "@/shell/counts.ts";
import { FLEET_POLL_OFFLINE_S } from "@/features/fleet/index.ts";
import { spacecraftRow } from "@/features/fleet/fixtures.test-support.ts";
import { usePointTrend } from "./useInvestigate.ts";
import { useFleetSpacecraft } from "@/features/fleet/index.ts";

/**
 * QA-12501: a craft in contact pushes `telemetry` and `limits` hints all the time. The reads those
 * hints affect (the row, the history, the limit intervals, the shell's counts) refetch in ONE tick,
 * once per window, and none waits for another. A fake socket delivers the hints; the clock is fake.
 */
const sockets = vi.hoisted(() => ({
  handlers: [] as Array<(hint: unknown) => void>,
  resyncs: [] as Array<() => void>,
  connection: null as null | { value: string },
}));
vi.mock("@/live/useChannelEvent.ts", () => ({
  useChannelEvent: (
    _topic: unknown,
    _event: string,
    _read: unknown,
    h: { onEvent: (hint: unknown) => void; onResync?: () => void },
  ) => {
    sockets.handlers.push(h.onEvent);
    if (h.onResync) sockets.resyncs.push(h.onResync);
  },
}));
vi.mock("@/live/socket.ts", async (original) => {
  const { ref: vueRef } = await import("vue");
  sockets.connection = vueRef("live");
  return {
    ...(await original<typeof import("@/live/socket.ts")>()),
    useConnection: () => sockets.connection,
  };
});

let row = spacecraftRow(4);
const POINT = pointId("EPS.VBAT");
const craft = ref("scid:4" as SpacecraftLocator);

type Asked = { path: string; at: number };
let asked: Asked[] = [];
/** Paths the fake server never answers (a slow row), by fragment. */
let hang: string[] = [];
function serve() {
  vi.stubGlobal("fetch", (input: unknown) => {
    const url = new URL(String(input), "http://x");
    const path = url.pathname.replace(/^\/api\/v1\/missions\/[^/]+/, "");
    asked.push({ path, at: Date.now() });
    if (hang.some((h) => path.includes(h))) return new Promise<Response>(() => undefined);
    const body = path.startsWith("/fleet/spacecraft/")
      ? { spacecraft: row, prev: null, next: null }
      : {};
    return Promise.resolve(Response.json({ data: body }));
  });
}

const hint = (...resources: Array<"telemetry" | "limits" | "alarms">): InvalidateHint => ({
  resources,
  scopes: resources.includes("telemetry")
    ? { telemetry: { spacecraft_ids: [row.id] }, commanding: undefined }
    : undefined,
});
const push = (h: InvalidateHint) => {
  for (const on of sockets.handlers) on(h);
};
const kinds = (list: Asked[]) =>
  list.map((a) => a.path.replace(/\/telemetry\/points\/[^/]+/, "/points"));
const settle = async () => {
  for (let i = 0; i < 20; i++) await Promise.resolve();
};

const connection = () => {
  if (!sockets.connection) throw new Error("the fake socket was not created");
  return sockets.connection;
};

let scope: ReturnType<typeof effectScope>;
function mount() {
  scope = effectScope();
  const mounted = scope.run(() => {
    const mission = ref(missionId("m-1"));
    const fleet = useFleetSpacecraft(mission, ref(scid(4)));
    const trend = usePointTrend(mission, craft, ref(POINT), ref("1h"), ref(spacecraftId(row.id)));
    const counts = useOpsCounts(mission);
    return { fleet, trend, counts };
  });
  if (!mounted) throw new Error("no scope");
  return mounted;
}

beforeEach(async () => {
  vi.useFakeTimers();
  vi.setSystemTime(new Date("2026-12-20T12:00:00Z"));
  sockets.handlers.length = 0;
  sockets.resyncs.length = 0;
  connection().value = "live";
  row = spacecraftRow(4);
  asked = [];
  hang = [];
  serve();
});
afterEach(() => {
  scope.stop();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

async function mountAndLoad() {
  const m = mount();
  await settle();
  asked = [];
  return m;
}

describe("a push to a screen of a craft in contact (QA-12501)", () => {
  it("telemetry and limits hints of one write refetch the row, history, intervals and counts once each, in one tick", async () => {
    await mountAndLoad();
    for (let i = 0; i < 40; i++) {
      push(hint("telemetry"));
      push(hint("limits"));
      await vi.advanceTimersByTimeAsync(5);
    }
    await vi.advanceTimersByTimeAsync(400);
    expect(kinds(asked).sort()).toEqual(
      [
        "/fleet/spacecraft/scid%3A4",
        "/counts",
        "/points/history",
        "/limits/points/EPS.VBAT/intervals",
      ].sort(),
    );
    expect(new Set(asked.map((a) => a.at)).size).toBe(1);
  });

  it("a read does not wait for the row: with the row never answering, the history and the intervals still start with it", async () => {
    await mountAndLoad();
    hang = ["/fleet/spacecraft/"];
    push(hint("telemetry"));
    push(hint("limits"));
    await vi.advanceTimersByTimeAsync(400);
    const history = asked.find((a) => a.path.endsWith("/history"));
    const intervals = asked.find((a) => a.path.endsWith("/intervals"));
    const rowRead = asked.find((a) => a.path.startsWith("/fleet/spacecraft/"));
    expect(history).toBeDefined();
    expect(intervals).toBeDefined();
    expect(rowRead).toBeDefined();
    expect(history?.at).toBe(rowRead?.at);
    expect(intervals?.at).toBe(rowRead?.at);
  });

  it("telemetry alone reads the history and not the row: the push patches when the craft was last heard", async () => {
    const { fleet } = await mountAndLoad();
    push(hint("telemetry"));
    await vi.advanceTimersByTimeAsync(400);
    // The shell's counts follow telemetry too (its own, longer gap); the row does not.
    expect(kinds(asked).sort()).toEqual(["/counts", "/points/history"]);
    const state = fleet.state.value;
    expect(state.status === "ready" && state.value.spacecraft.last_received_at).toBe(
      "2026-12-20T12:00:00.000Z",
    );
  });

  it("a sustained stream stays at one tick per 2 s window, and every tick starts its reads together", async () => {
    await mountAndLoad();
    for (let ms = 0; ms < 20_000; ms += 100) {
      push(hint("telemetry"));
      push(hint("limits"));
      await vi.advanceTimersByTimeAsync(100);
    }
    const ticks = new Map<number, string[]>();
    for (const a of asked) ticks.set(a.at, [...(ticks.get(a.at) ?? []), a.path]);
    // 20 s: at most one tick per 2 s window (11 with the first), none repeats a read inside it.
    expect(ticks.size).toBeLessThanOrEqual(11);
    for (const paths of ticks.values()) expect(new Set(paths).size).toBe(paths.length);
    // The history is read on every tick.
    expect(asked.filter((a) => a.path.endsWith("/history")).length).toBe(ticks.size);
  });

  it("a fresh row is not read for telemetry, a stale one is (its state is about to change)", async () => {
    row = spacecraftRow(4, { stale: true });
    await mountAndLoad();
    push(hint("telemetry"));
    await vi.advanceTimersByTimeAsync(400);
    expect(kinds(asked).sort()).toEqual(
      ["/counts", "/fleet/spacecraft/scid%3A4", "/points/history"].sort(),
    );
  });
});

describe("the stale state when the socket is not live", () => {
  it("polls the row every 30 s instead of waiting for pushes, shows the value it holds, and reads once on return", async () => {
    const { fleet } = await mountAndLoad();
    connection().value = "offline";
    await settle();
    await vi.advanceTimersByTimeAsync(FLEET_POLL_OFFLINE_S * 1000);
    expect(kinds(asked)).toEqual(["/fleet/spacecraft/scid%3A4"]);
    expect(fleet.state.value.status).toBe("ready");
    asked = [];
    connection().value = "live";
    await vi.advanceTimersByTimeAsync(2100);
    expect(kinds(asked)).toEqual(["/fleet/spacecraft/scid%3A4"]);
  });

  it("a reconnect refetches every live read at once", async () => {
    await mountAndLoad();
    for (const resync of sockets.resyncs) resync();
    await settle();
    expect(kinds(asked)).toEqual(expect.arrayContaining(["/points/history", "/counts"]));
    expect(new Set(asked.map((a) => a.at)).size).toBe(1);
  });

  it("while offline a hint that was queued is not patched in as heard", async () => {
    const { fleet } = await mountAndLoad();
    connection().value = "offline";
    await settle();
    push(hint("telemetry"));
    const state = fleet.state.value;
    expect(state.status === "ready" && state.value.spacecraft.last_received_at).toBe(
      row.last_received_at,
    );
  });
});

import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, ref, type Ref } from "vue";
import { missionId } from "@/api/index.ts";
import { fleetOf, matchedCountsOf, spacecraftRow } from "./fixtures.test-support.ts";
import { FLEET_HEARTBEAT_STALE_MS, isSilent } from "./heartbeat.ts";
import { useFleetRoster } from "./useFleetRoster.ts";

type Handlers = { onEvent: (payload: unknown) => void };
const hooks = vi.hoisted(() => ({
  handlers: null as null | { onEvent: (payload: unknown) => void },
  connection: null as null | { value: string },
}));

vi.mock("@/live/index.ts", async () => {
  const { ref: vueRef } = await import("vue");
  hooks.connection = vueRef("live");
  return {
    useConnection: () => hooks.connection,
    useChannelSubscription: () => ({ resubscribe: () => undefined }),
    useMissionInvalidation: () => undefined,
    useChannelEvent: (_t: unknown, _e: unknown, _r: unknown, handlers: Handlers) => {
      hooks.handlers = handlers;
    },
  };
});
vi.mock("./live.ts", async (original) => ({
  ...(await original<typeof import("./live.ts")>()),
  applyFleetPush: (seq: number) => ({ ok: true, seq: seq + 1 }),
}));

let gets = 0;
beforeEach(() => {
  vi.useFakeTimers();
  vi.setSystemTime(new Date("2026-12-17T12:00:00Z"));
  gets = 0;
  hooks.handlers = null;
  if (hooks.connection) hooks.connection.value = "live";
  // The read is the data (R50a): one page of one spacecraft, then nothing more.
  vi.stubGlobal("fetch", () => {
    gets += 1;
    const { spacecraft, ...envelope } = fleetOf([spacecraftRow(1)]);
    const matched_counts = matchedCountsOf(spacecraft);
    const body = {
      data: { ...envelope, matched: 1, matched_counts, spacecraft },
      meta: { next_cursor: null },
    };
    return Promise.resolve(Response.json(body));
  });
});
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

/** A tick of the push with nothing in it: the envelope, no layout rows, nothing heard or removed. */
const heartbeat = () => {
  const { spacecraft: _rows, ...envelope } = fleetOf([spacecraftRow(1)]);
  return { ...envelope, seq: 2, full: false, layout: [], heard: {}, removed: [] };
};
const mount = () => {
  const scope = effectScope();
  const m = scope.run(() =>
    useFleetRoster(ref(missionId("m-1")) as Ref<ReturnType<typeof missionId>>),
  );
  if (!m) throw new Error("no scope");
  return { fleet: m, stop: () => scope.stop() };
};
const staleOf = (m: ReturnType<typeof mount>) => {
  const s = m.fleet.state.value;
  return s.status === "ready" ? (s.stale ?? null) : "not ready";
};

describe("isSilent", () => {
  it("is silent only past the limit", () => {
    const at = new Date(0);
    expect(isSilent(at, FLEET_HEARTBEAT_STALE_MS)).toBe(false);
    expect(isSilent(at, FLEET_HEARTBEAT_STALE_MS + 1)).toBe(true);
  });
});

describe("the fleet push heartbeat (QA-2412, realtime.md)", () => {
  it("stays fresh through one missed tick, then is stale with the same value and a GET fallback", async () => {
    const m = mount();
    await vi.advanceTimersByTimeAsync(0);
    const before = gets;
    hooks.handlers?.onEvent(heartbeat());
    expect(staleOf(m)).toBeNull();
    await vi.advanceTimersByTimeAsync(20_000);
    expect(staleOf(m)).toBeNull();
    await vi.advanceTimersByTimeAsync(10_000);
    expect(staleOf(m)).toMatchObject({ reason: "no_heartbeat" });
    expect(
      m.fleet.state.value.status === "ready" && m.fleet.state.value.value.spacecraft,
    ).toHaveLength(1);
    expect(gets).toBeGreaterThan(before);
    m.stop();
  });

  it("the next push is current again", async () => {
    const m = mount();
    hooks.handlers?.onEvent(heartbeat());
    await vi.advanceTimersByTimeAsync(30_000);
    expect(staleOf(m)).not.toBeNull();
    hooks.handlers?.onEvent(heartbeat());
    expect(staleOf(m)).toBeNull();
    m.stop();
  });
});

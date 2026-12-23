import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, ref } from "vue";
import type { MissionId } from "@/api/ids.ts";
import type { InvalidateHint } from "./invalidateHint.ts";

let deliver: (hint: InvalidateHint) => void = () => undefined;
let resync: () => void = () => undefined;
vi.mock("./useChannelEvent.ts", () => ({
  useChannelEvent: (
    _topic: unknown,
    _event: string,
    _read: unknown,
    handlers: { onEvent: (hint: InvalidateHint) => void; onResync?: () => void },
  ) => {
    deliver = handlers.onEvent;
    resync = handlers.onResync ?? (() => undefined);
  },
}));

const { hintTouches, useMissionInvalidation } = await import("./mission.ts");

const telemetry = (ids?: string[]): InvalidateHint => ({
  resources: ["telemetry"],
  scopes: ids ? { telemetry: { spacecraft_ids: ids }, commanding: undefined } : undefined,
});
const commanding = (ids?: string[]): InvalidateHint => ({
  resources: ["commanding"],
  scopes: ids ? { telemetry: undefined, commanding: { command_group_ids: ids } } : undefined,
});

describe("hintTouches", () => {
  const wanted = new Set(["telemetry", "commanding"]);
  it("an unscoped hint touches every screen that depends on the resource", () => {
    expect(hintTouches(telemetry(), wanted, { spacecraftIds: () => ["sc-1"] })).toBe(true);
    expect(hintTouches(commanding(), wanted, { commandGroupIds: () => ["g-1"] })).toBe(true);
  });
  it("a scoped hint touches a screen that shows a named id, or an aggregate", () => {
    expect(
      hintTouches(telemetry(["sc-1", "sc-2"]), wanted, { spacecraftIds: () => ["sc-2"] }),
    ).toBe(true);
    expect(hintTouches(telemetry(["sc-1"]), wanted)).toBe(true);
    expect(hintTouches(commanding(["g-1"]), wanted, { commandGroupIds: () => null })).toBe(true);
  });
  it("a scoped hint for other ids touches nothing", () => {
    expect(hintTouches(telemetry(["sc-1"]), wanted, { spacecraftIds: () => ["sc-9"] })).toBe(false);
    expect(hintTouches(telemetry(["sc-1"]), wanted, { spacecraftIds: () => [] })).toBe(false);
    expect(hintTouches(commanding(["g-1"]), wanted, { commandGroupIds: () => ["g-2"] })).toBe(
      false,
    );
  });
  it("only the resources the screen wants count, and other resources are never scoped", () => {
    expect(hintTouches({ resources: ["alarms"], scopes: undefined }, wanted)).toBe(false);
    expect(
      hintTouches({ resources: ["alarms"], scopes: undefined }, new Set(["alarms"]), {
        spacecraftIds: () => [],
      }),
    ).toBe(true);
  });
});

describe("useMissionInvalidation", () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  function mount(focus?: Parameters<typeof useMissionInvalidation>[3]) {
    const refetch = vi.fn();
    effectScope().run(() =>
      useMissionInvalidation(ref("m-1" as MissionId), ["telemetry"], refetch, focus),
    );
    return refetch;
  }

  it("an unrelated scope makes 0 refetches, however many arrive", () => {
    const refetch = mount({ focus: { spacecraftIds: () => ["sc-9"] } });
    for (let i = 0; i < 100; i++) deliver(telemetry(["sc-1"]));
    vi.advanceTimersByTime(60_000);
    expect(refetch).not.toHaveBeenCalled();
  });

  it("a related scope makes one refetch at once", () => {
    const refetch = mount({ focus: { spacecraftIds: () => ["sc-1"] } });
    deliver(telemetry(["sc-1"]));
    expect(refetch).toHaveBeenCalledTimes(1);
  });

  it("a burst coalesces to the leading refetch and one trailing", () => {
    const refetch = mount();
    for (let i = 0; i < 50; i++) deliver(telemetry(["sc-1"]));
    expect(refetch).toHaveBeenCalledTimes(1);
    vi.advanceTimersByTime(2000);
    expect(refetch).toHaveBeenCalledTimes(2);
    vi.advanceTimersByTime(10_000);
    expect(refetch).toHaveBeenCalledTimes(2);
  });

  it("the throttle holds: a steady hint stream stays within 30 refetches a minute", () => {
    const refetch = mount({ focus: { spacecraftIds: () => ["sc-1"] } });
    for (let ms = 0; ms < 60_000; ms += 100) {
      deliver(telemetry(["sc-1"]));
      vi.advanceTimersByTime(100);
    }
    // The leading refetch plus one per 2 s window: 30 after the first, in the minute.
    expect(refetch.mock.calls.length - 1).toBeLessThanOrEqual(30);
    expect(refetch.mock.calls.length).toBeGreaterThan(20);
  });

  it("a reconnect refetches everything at once, scope or not", () => {
    const refetch = mount({ focus: { spacecraftIds: () => ["sc-9"] } });
    resync();
    expect(refetch).toHaveBeenCalledTimes(1);
  });

  it("together: a burst of hints is one refetch, a batch window after the first, never before", () => {
    const refetch = mount({ together: true });
    for (let i = 0; i < 50; i++) deliver(telemetry(["sc-1"]));
    expect(refetch).not.toHaveBeenCalled();
    vi.advanceTimersByTime(250);
    expect(refetch).toHaveBeenCalledTimes(1);
    vi.advanceTimersByTime(10_000);
    expect(refetch).toHaveBeenCalledTimes(1);
  });

  it("together: `when` decides whether a hint refetches, `onTouch` runs for every hint that reaches the read", () => {
    const refetch = vi.fn();
    const touched = vi.fn();
    let wanted = false;
    effectScope().run(() =>
      useMissionInvalidation(ref("m-1" as MissionId), ["telemetry"], refetch, {
        together: true,
        onTouch: touched,
        when: () => wanted,
      }),
    );
    deliver(telemetry(["sc-1"]));
    vi.advanceTimersByTime(5000);
    expect(touched).toHaveBeenCalledTimes(1);
    expect(refetch).not.toHaveBeenCalled();
    wanted = true;
    deliver(telemetry(["sc-1"]));
    vi.advanceTimersByTime(300);
    expect(touched).toHaveBeenCalledTimes(2);
    expect(refetch).toHaveBeenCalledTimes(1);
  });

  it("together: a reconnect refetches at once", () => {
    const refetch = mount({ together: true, focus: { spacecraftIds: () => ["sc-9"] } });
    resync();
    expect(refetch).toHaveBeenCalledTimes(1);
  });
});

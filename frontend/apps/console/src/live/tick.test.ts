import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { TICK_BATCH_MS, joinTick } from "./tick.ts";

/**
 * QA-12501: the reads of one screen that a push affects refetch together, in one tick, each at most
 * once per window, and only once the screen has settled.
 */
describe("joinTick", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-12-20T12:00:00Z"));
  });
  afterEach(() => vi.useRealTimers());

  const always = () => true;
  function members(gap = 2000, settled: () => boolean = always) {
    const log: Array<{ name: string; at: number }> = [];
    const join = (name: string, g = gap) =>
      joinTick(g, () => log.push({ name, at: Date.now() }), settled);
    return { log, join };
  }

  it("members marked at different moments of one batch window start in the same tick", () => {
    const { log, join } = members();
    const row = join("row");
    const history = join("history");
    const intervals = join("intervals");
    history.mark();
    vi.advanceTimersByTime(60);
    intervals.mark();
    vi.advanceTimersByTime(60);
    row.mark();
    expect(log).toEqual([]);
    vi.advanceTimersByTime(TICK_BATCH_MS);
    expect(log.map((l) => l.name).sort()).toEqual(["history", "intervals", "row"]);
    expect(new Set(log.map((l) => l.at)).size).toBe(1);
  });

  it("a burst makes one refetch per member per window, and the next window one more", () => {
    const { log, join } = members();
    const a = join("a");
    const b = join("b");
    for (let i = 0; i < 120; i++) {
      a.mark();
      b.mark();
      vi.advanceTimersByTime(16);
    }
    // 120 marks over about 1.9 s: one tick for the first batch window only.
    expect(log.filter((l) => l.name === "a")).toHaveLength(1);
    vi.advanceTimersByTime(2000);
    expect(log.filter((l) => l.name === "a")).toHaveLength(2);
    expect(new Set(log.map((l) => l.at)).size).toBe(2);
    vi.advanceTimersByTime(20_000);
    expect(log).toHaveLength(4);
  });

  it("a member that was not pushed to does not refetch", () => {
    const { log, join } = members();
    const a = join("a");
    join("b");
    a.mark();
    vi.advanceTimersByTime(5000);
    expect(log.map((l) => l.name)).toEqual(["a"]);
  });

  it("a slower member waits for its own gap and then joins the tick that is due", () => {
    const { log, join } = members();
    const fast = join("fast");
    const slow = join("slow", 10_000);
    fast.mark();
    slow.mark();
    vi.advanceTimersByTime(TICK_BATCH_MS);
    expect(log.map((l) => l.name).sort()).toEqual(["fast", "slow"]);
    log.length = 0;
    fast.mark();
    slow.mark();
    vi.advanceTimersByTime(2000);
    expect(log.map((l) => l.name)).toEqual(["fast"]);
    for (let ms = 0; ms < 8000; ms += 100) {
      fast.mark();
      vi.advanceTimersByTime(100);
    }
    const slowAt = log.find((l) => l.name === "slow")?.at;
    expect(slowAt).toBeDefined();
    expect(
      log
        .filter((l) => l.at === slowAt)
        .map((l) => l.name)
        .sort(),
    ).toEqual(["fast", "slow"]);
  });

  it("holds every refetch while the screen is still loading, then starts them together", () => {
    let settled = false;
    const { log, join } = members(2000, () => settled);
    const a = join("a");
    const b = join("b");
    a.mark();
    vi.advanceTimersByTime(300);
    b.mark();
    vi.advanceTimersByTime(3000);
    expect(log).toEqual([]);
    settled = true;
    vi.advanceTimersByTime(TICK_BATCH_MS);
    expect(log.map((l) => l.name).sort()).toEqual(["a", "b"]);
    expect(new Set(log.map((l) => l.at)).size).toBe(1);
  });

  it("runNow (a reconnect) refetches at once whatever the window and the screen's state", () => {
    const { log, join } = members(2000, () => false);
    const a = join("a");
    a.runNow();
    expect(log.map((l) => l.name)).toEqual(["a"]);
  });

  it("a member that left is not refetched, and the last to leave stops the timer", () => {
    const { log, join } = members();
    const a = join("a");
    a.mark();
    a.leave();
    vi.advanceTimersByTime(5000);
    expect(log).toEqual([]);
    expect(vi.getTimerCount()).toBe(0);
  });
});

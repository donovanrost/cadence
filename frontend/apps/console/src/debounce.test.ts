import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope } from "vue";
import { createDebouncer, useDebounce } from "./debounce.ts";

beforeEach(() => vi.useFakeTimers());
afterEach(() => vi.useRealTimers());

describe("debouncer", () => {
  it("fires only the last call, after the delay", () => {
    const d = createDebouncer(100);
    const fn = vi.fn<(arg?: string) => void>();
    d.run(() => fn("a"));
    vi.advanceTimersByTime(50);
    d.run(() => fn("b"));
    expect(d.pending()).toBe(true);
    vi.advanceTimersByTime(99);
    expect(fn).not.toHaveBeenCalled();
    vi.advanceTimersByTime(1);
    expect(fn).toHaveBeenCalledExactlyOnceWith("b");
    expect(d.pending()).toBe(false);
  });
  it("cancel drops the pending call", () => {
    const d = createDebouncer(100);
    const fn = vi.fn<(arg?: string) => void>();
    d.run(fn);
    d.cancel();
    vi.advanceTimersByTime(200);
    expect(fn).not.toHaveBeenCalled();
    expect(d.pending()).toBe(false);
  });
  it("useDebounce clears its timer when the scope ends", () => {
    const scope = effectScope();
    const fn = vi.fn<(arg?: string) => void>();
    scope.run(() => useDebounce(100).run(fn));
    scope.stop();
    vi.advanceTimersByTime(200);
    expect(fn).not.toHaveBeenCalled();
  });
});

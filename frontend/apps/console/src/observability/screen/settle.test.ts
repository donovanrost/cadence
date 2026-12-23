import { effectScope, nextTick, ref } from "vue";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import {
  createSettleGate,
  holdWhile,
  SETTLE_QUIET_MS,
  useRevealOrder,
  zoneScope,
} from "./settle.ts";
import type { ScreenScope } from "./tracker.ts";

beforeEach(() => vi.useFakeTimers());
afterEach(() => vi.useRealTimers());

describe("createSettleGate", () => {
  it("settles after the quiet time with no reads", () => {
    const gate = createSettleGate();
    expect(gate.settled.value).toBe(false);
    vi.advanceTimersByTime(SETTLE_QUIET_MS);
    expect(gate.settled.value).toBe(true);
  });

  it("waits for every hold, and for the quiet time after the last release", () => {
    const gate = createSettleGate();
    const first = gate.hold();
    vi.advanceTimersByTime(SETTLE_QUIET_MS * 5);
    expect(gate.settled.value).toBe(false);
    first();
    vi.advanceTimersByTime(SETTLE_QUIET_MS - 1);
    expect(gate.settled.value).toBe(false);
    vi.advanceTimersByTime(1);
    expect(gate.settled.value).toBe(true);
  });

  it("does not settle between a read and the read it chains to", () => {
    const gate = createSettleGate();
    const record = gate.hold();
    record();
    vi.advanceTimersByTime(SETTLE_QUIET_MS - 10);
    const schema = gate.hold(); // the form's schema read, started by the record's render
    vi.advanceTimersByTime(SETTLE_QUIET_MS * 3);
    expect(gate.settled.value).toBe(false);
    schema();
    vi.advanceTimersByTime(SETTLE_QUIET_MS);
    expect(gate.settled.value).toBe(true);
  });

  it("latches: a later hold does not hide what was revealed", () => {
    const gate = createSettleGate();
    vi.advanceTimersByTime(SETTLE_QUIET_MS);
    gate.hold();
    expect(gate.settled.value).toBe(true);
  });

  it("ignores a second release", () => {
    const gate = createSettleGate();
    const a = gate.hold();
    const b = gate.hold();
    a();
    a();
    vi.advanceTimersByTime(SETTLE_QUIET_MS * 2);
    expect(gate.settled.value).toBe(false);
    b();
    vi.advanceTimersByTime(SETTLE_QUIET_MS);
    expect(gate.settled.value).toBe(true);
  });
});

describe("holdWhile", () => {
  it("holds while the condition is true", async () => {
    const gate = createSettleGate();
    const pending = ref(true);
    const scope = effectScope();
    scope.run(() => holdWhile(gate, () => pending.value));
    vi.advanceTimersByTime(SETTLE_QUIET_MS * 2);
    expect(gate.settled.value).toBe(false);
    pending.value = false;
    await nextTick();
    vi.advanceTimersByTime(SETTLE_QUIET_MS);
    expect(gate.settled.value).toBe(true);
    scope.stop();
  });

  it("releases when its scope ends", () => {
    const gate = createSettleGate();
    const scope = effectScope();
    scope.run(() => holdWhile(gate, () => true));
    scope.stop();
    vi.advanceTimersByTime(SETTLE_QUIET_MS);
    expect(gate.settled.value).toBe(true);
  });
});

describe("zoneScope", () => {
  it("holds the gate for each read and still reports it to the parent", () => {
    const gate = createSettleGate();
    const seen: string[] = [];
    const parent: ScreenScope = {
      begin: (label) => {
        seen.push(`begin ${label}`);
        return (outcome) => void seen.push(`end ${label} ${outcome}`);
      },
      beginFrame: () => () => undefined,
      markStale: () => () => undefined,
    };
    const done = zoneScope(parent, gate).begin("Editor");
    vi.advanceTimersByTime(SETTLE_QUIET_MS * 2);
    expect(gate.settled.value).toBe(false);
    done("ok");
    vi.advanceTimersByTime(SETTLE_QUIET_MS);
    expect(gate.settled.value).toBe(true);
    expect(seen).toEqual(["begin Editor", "end Editor ok"]);
  });

  it("works without a screen scope", () => {
    const gate = createSettleGate();
    const done = zoneScope(null, gate).begin("Editor");
    done("failed");
    vi.advanceTimersByTime(SETTLE_QUIET_MS);
    expect(gate.settled.value).toBe(true);
  });
});

describe("useRevealOrder", () => {
  it("draws a section only after every section above it has loaded", async () => {
    const summary = ref(true);
    const daily = ref(true);
    const lost = ref(true);
    const scope = effectScope();
    const shown = scope.run(() =>
      useRevealOrder([() => summary.value, () => daily.value, () => lost.value]),
    );
    if (!shown) throw new Error("scope did not run");
    vi.advanceTimersByTime(5);
    expect(shown.map((s) => s.value)).toEqual([true, false, false]);
    // The last answers first: it stays out of sight, and so does what is above it.
    lost.value = false;
    await nextTick();
    vi.advanceTimersByTime(5);
    expect(shown.map((s) => s.value)).toEqual([true, false, false]);
    summary.value = false;
    await nextTick();
    vi.advanceTimersByTime(5);
    expect(shown.map((s) => s.value)).toEqual([true, true, false]);
    daily.value = false;
    await nextTick();
    vi.advanceTimersByTime(5);
    expect(shown.map((s) => s.value)).toEqual([true, true, true]);
    scope.stop();
  });
});

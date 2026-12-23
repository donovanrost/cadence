import { describe, expect, it, vi } from "vite-plus/test";
import { createSettleGate, SETTLE_QUIET_MS, zoneScope } from "./settle.ts";
import { createTracker, NEVER_READY_MS, type Marks, type ReadyResult } from "./tracker.ts";

function harness() {
  let time = 0;
  let frames: (() => void)[] = [];
  let macros: (() => void)[] = [];
  const timers: { at: number; run: () => void; live: boolean }[] = [];
  const log: string[] = [];
  const readies: ReadyResult[] = [];
  const rests: ReadyResult[] = [];
  const never: (readonly string[])[] = [];
  const states: string[] = [];
  const failures: string[] = [];
  const marks: Marks = {
    navStart: () => log.push("nav-start"),
    epochStart: ({ seq, route }) => log.push(`epoch:${seq}:${route}`),
    rest: (r) => rests.push(r),
    ready: (r) => readies.push(r),
    never: ({ pending }) => never.push(pending),
    state: (s) => states.push(s),
    remoteFailed: (label, detail) => failures.push(`${label}:${detail.kind}`),
  };
  const tracker = createTracker(
    {
      now: () => time,
      frame: (cb) => frames.push(cb),
      macrotask: (cb) => macros.push(cb),
      after: (ms, run) => {
        const timer = { at: time + ms, run, live: true };
        timers.push(timer);
        return () => {
          timer.live = false;
        };
      },
    },
    marks,
  );
  /** One frame, then the macrotasks it scheduled. */
  const tick = (ms = 16) => {
    time += ms;
    const f = frames;
    frames = [];
    for (const cb of f) cb();
    const m = macros;
    macros = [];
    for (const cb of m) cb();
  };
  const advance = (ms: number) => {
    time += ms;
    for (const t of timers) if (t.live && t.at <= time) t.run();
  };
  const go = (name = "ops.fleet", key = "{}", isPublic = false) => {
    tracker.navigationStart();
    tracker.navigationDone({ name, key, isPublic });
  };
  const boot = () => {
    tracker.scopeMounted();
    tracker.setShellReady(true);
  };
  return { tracker, tick, advance, go, boot, log, readies, rests, never, states, failures };
}

describe("screen ready tracker", () => {
  it("is settled before the first screen and after a screen's ready mark, not while it loads (QA-12501)", () => {
    const h = harness();
    expect(h.tracker.settled()).toBe(true);
    h.go();
    h.boot();
    const done = h.tracker.scope.begin("fleet");
    expect(h.tracker.settled()).toBe(false);
    done("ok");
    h.tick();
    expect(h.tracker.settled()).toBe(false);
    h.tick();
    expect(h.readies).toHaveLength(1);
    expect(h.tracker.settled()).toBe(true);
    // A refetch after the ready mark does not unsettle it.
    h.tracker.scope.begin("fleet again");
    expect(h.tracker.settled()).toBe(true);
    h.go("ops.spacecraft");
    expect(h.tracker.settled()).toBe(false);
  });

  it("is ready on the second frame when nothing is pending, measured from the time origin when cold", () => {
    const h = harness();
    h.go();
    h.boot();
    h.tick();
    expect(h.readies).toHaveLength(0);
    h.tick();
    expect(h.readies).toHaveLength(1);
    expect(h.readies[0]).toMatchObject({
      route: "ops.fleet",
      cold: true,
      start: 0,
      state: "nominal",
    });
    expect(h.readies[0]?.end).toBe(32);
    expect(h.rests).toHaveLength(1);
  });

  it("waits for a read and counts a failed one as resolved but degraded", () => {
    const h = harness();
    h.go();
    h.boot();
    const done = h.tracker.scope.begin("FleetScreen");
    h.tick();
    h.tick();
    expect(h.readies).toHaveLength(0);
    done("failed", { kind: "unavailable", status: 503 });
    h.tick();
    h.tick();
    expect(h.readies[0]).toMatchObject({
      state: "degraded",
      remotes: 1,
      lastRemote: "FleetScreen",
    });
    expect(h.failures).toEqual(["FleetScreen:unavailable"]);
  });

  it("does not read as ready between a read and the child read it mounts (two-frame rule)", () => {
    const h = harness();
    h.go();
    h.boot();
    const parent = h.tracker.scope.begin("Parent");
    h.tick();
    parent("ok");
    h.tick(); // frame A: all clear
    const child = h.tracker.scope.begin("Child"); // mounted after the parent's flush
    h.tick();
    expect(h.readies).toHaveLength(0);
    child("ok");
    h.tick();
    expect(h.readies).toHaveLength(0);
    h.tick();
    expect(h.readies).toHaveLength(1);
    expect(h.readies[0]?.remotes).toBe(2);
  });

  it("holds ready for the first frame, but screen-rest does not wait for it", () => {
    const h = harness();
    h.go();
    h.boot();
    h.tracker.setConnection("live");
    const frame = h.tracker.scope.beginFrame("fleet");
    h.tick();
    h.tick();
    expect(h.readies).toHaveLength(0);
    expect(h.rests).toHaveLength(1);
    frame("ok");
    h.tick();
    h.tick();
    expect(h.readies[0]).toMatchObject({ state: "nominal", frames: 1, restMs: 32 });
  });

  it("an offline socket turns the wait for a frame into ready and stale", () => {
    const h = harness();
    h.go();
    h.boot();
    h.tracker.setConnection("connecting");
    h.tracker.scope.beginFrame("fleet");
    h.tick();
    h.tick();
    expect(h.readies).toHaveLength(0);
    h.tracker.setConnection("offline");
    h.tick();
    h.tick();
    expect(h.readies[0]?.state).toBe("stale");
  });

  it("a malformed first frame is degraded", () => {
    const h = harness();
    h.go();
    h.boot();
    h.tracker.scope.beginFrame("view")("malformed");
    h.tick();
    h.tick();
    expect(h.readies[0]?.state).toBe("degraded");
  });

  it("markStale makes the state stale, also after ready", () => {
    const h = harness();
    h.go();
    h.boot();
    h.tick();
    h.tick();
    expect(h.readies[0]?.state).toBe("nominal");
    h.tracker.scope.markStale();
    expect(h.states).toEqual(["stale"]);
  });

  it("a hold is released, two holds need two releases, and a release twice counts once", () => {
    const h = harness();
    h.go();
    h.boot();
    h.tick();
    h.tick();
    const a = h.tracker.scope.markStale();
    const b = h.tracker.scope.markStale();
    a();
    a();
    expect(h.states).toEqual(["stale", "stale", "stale"]);
    b();
    expect(h.states.at(-1)).toBe("nominal");
  });

  it("a read or a settle token is released once, and a failure after ready does not change the mark", () => {
    const h = harness();
    h.go();
    h.boot();
    const done = h.tracker.scope.begin("A");
    done("ok");
    done("failed");
    h.tick();
    h.tick();
    expect(h.readies[0]?.state).toBe("nominal");
    const late = h.tracker.scope.begin("B");
    late("failed", { kind: "unavailable", status: 500 });
    expect(h.states).toEqual([]);
    expect(h.failures).toEqual(["B:unavailable"]);
  });

  it("a cancelled read releases the screen without counting a failure", () => {
    const h = harness();
    h.go();
    h.boot();
    h.tracker.scope.begin("A")("cancelled");
    h.tick();
    h.tick();
    expect(h.readies[0]).toMatchObject({ state: "nominal", lastRemote: null });
  });

  it("waits for the shell, except on a public route", () => {
    const h = harness();
    h.go();
    h.tracker.scopeMounted();
    h.tick();
    h.tick();
    expect(h.readies).toHaveLength(0);
    const p = harness();
    p.go("auth.sign-in", "{}", true);
    p.tracker.scopeMounted();
    p.tick();
    p.tick();
    expect(p.readies).toHaveLength(1);
  });

  it("reports bootMs on a cold load only", () => {
    const h = harness();
    h.go();
    h.tick(50);
    h.boot();
    h.tick();
    h.tick();
    expect(h.readies[0]?.bootMs).toBe(50);
    h.go("ops.now");
    h.tick();
    h.tick();
    expect(h.readies[1]).toMatchObject({ route: "ops.now", cold: false, bootMs: null });
  });

  it("times a warm navigation from the first beforeEach of a redirect chain", () => {
    const h = harness();
    h.go();
    h.boot();
    h.tick();
    h.tick();
    h.tick(100);
    h.tracker.navigationStart(); // the original navigation
    h.tick(40);
    h.tracker.navigationStart(); // the redirect: same chain, keeps the first clock
    h.tracker.navigationDone({ name: "ops.now", key: "{}", isPublic: false });
    h.tick();
    h.tick();
    const r = h.readies[1];
    expect(h.log.filter((l) => l === "nav-start")).toHaveLength(2);
    expect(r?.start).toBe(32 + 100);
    expect(r?.end).toBe(32 + 100 + 40 + 32);
  });

  it("a query-only navigation opens no epoch; a param change does", () => {
    const h = harness();
    h.go("ops.spacecraft", '{"scId":"1"}');
    h.boot();
    h.tick();
    h.tick();
    h.go("ops.spacecraft", '{"scId":"1"}');
    expect(h.log.filter((l) => l.startsWith("epoch"))).toHaveLength(1);
    h.go("ops.spacecraft", '{"scId":"2"}');
    expect(h.log.filter((l) => l.startsWith("epoch"))).toHaveLength(2);
  });

  it("a failed navigation clears the pending clock", () => {
    const h = harness();
    h.go();
    h.boot();
    h.tick();
    h.tick();
    h.tick(500);
    h.tracker.navigationStart();
    h.tracker.navigationFailed();
    h.tick(10);
    h.go("ops.now");
    h.tick();
    h.tick();
    expect(h.readies[1]?.start).toBe(32 + 500 + 10);
  });

  it("names what is pending when the screen is not ready after 15 s", () => {
    const h = harness();
    h.go();
    h.boot();
    h.tracker.scope.begin("SourceScreen");
    h.tracker.scope.beginFrame("fleet");
    h.tick();
    h.advance(NEVER_READY_MS);
    expect(h.never).toEqual([["SourceScreen", "fleet"]]);
  });

  it("says shell when that is what never came", () => {
    const h = harness();
    h.go();
    h.tracker.scopeMounted();
    h.advance(NEVER_READY_MS);
    expect(h.never).toEqual([["shell"]]);
  });

  it("does not report never once ready, and a new epoch re-arms it", () => {
    const h = harness();
    h.go();
    h.boot();
    h.tick();
    h.tick();
    h.advance(NEVER_READY_MS + 1);
    expect(h.never).toEqual([]);
    h.go("ops.now");
    h.tracker.scope.begin("Slow");
    h.advance(NEVER_READY_MS + 1);
    expect(h.never).toEqual([["Slow"]]);
  });

  it("a late ready after never still publishes", () => {
    const h = harness();
    h.go();
    h.boot();
    const done = h.tracker.scope.begin("Slow");
    h.advance(NEVER_READY_MS);
    done("ok");
    h.tick();
    h.tick();
    expect(h.readies).toHaveLength(1);
  });

  it("an unmounted screen region holds ready", () => {
    const h = harness();
    h.go();
    h.tracker.setShellReady(true);
    h.tick();
    h.tick();
    expect(h.readies).toHaveLength(0);
    h.tracker.scopeMounted();
    h.tick();
    h.tick();
    expect(h.readies).toHaveLength(1);
  });

  it("a zone's reads count for ready, and the gate it holds opens only after they ended (QA-2002)", () => {
    vi.useFakeTimers();
    try {
      const h = harness();
      h.go();
      h.boot();
      const gate = createSettleGate();
      const zone = zoneScope(h.tracker.scope, gate);
      const record = zone.begin("Record");
      h.tick();
      h.tick();
      expect(h.readies).toHaveLength(0);
      record("ok");
      const schema = zone.begin("Schema"); // the form's read, chained off the record
      vi.advanceTimersByTime(SETTLE_QUIET_MS * 2);
      expect(gate.settled.value).toBe(false);
      expect(h.tracker.pending()).toEqual(["Schema"]);
      schema("ok");
      h.tick();
      h.tick();
      expect(h.readies).toHaveLength(1);
      expect(h.readies[0]?.remotes).toBe(2);
      vi.advanceTimersByTime(SETTLE_QUIET_MS);
      expect(gate.settled.value).toBe(true);
    } finally {
      vi.useRealTimers();
    }
  });
});

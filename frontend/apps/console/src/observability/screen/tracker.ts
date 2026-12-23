import type { ScreenOutcome } from "../sink.ts";

/**
 * The screen-ready state machine (qa F1 design section 5; docs/qa/targets.json `screen`). Pure: time,
 * frames and timers are injected, so the unit tests drive it by hand.
 *
 * A screen is ready when the navigation resolved, the shell is ready (non-public routes), the
 * screen region is mounted, no tracked read is pending and no awaited first live frame is pending
 * (or the socket is offline: ready and stale), and all that held on two consecutive frames and
 * the second frame was presented. `screen-rest` is the same without the first live frame.
 */

/** docs/qa/targets.json `screen.never_ready_ms`. */
export const NEVER_READY_MS = 15_000;

export type Connection = "connecting" | "live" | "offline";
export type ReadOutcome = "ok" | "failed" | "cancelled";
export type FrameOutcome = "ok" | "malformed" | "cancelled";
export type FailureDetail = Readonly<{ kind: string; status: number }>;

export type Clock = Readonly<{
  now: () => number;
  /** Runs `callback` after the next frame was produced. */
  frame: (callback: () => void) => void;
  /** Runs `callback` in a later macrotask (after the frame was presented). */
  macrotask: (callback: () => void) => void;
  after: (ms: number, callback: () => void) => () => void;
}>;

export type ReadyResult = Readonly<{
  route: string;
  seq: number;
  cold: boolean;
  start: number;
  end: number;
  state: Exclude<ScreenOutcome, "never">;
  remotes: number;
  frames: number;
  lastRemote: string | null;
  bootMs: number | null;
  restMs: number | null;
}>;

/** What the tracker publishes; marks.ts writes the DOM and the performance timeline. */
export type Marks = Readonly<{
  navStart: () => void;
  epochStart: (epoch: Readonly<{ seq: number; route: string }>) => void;
  rest: (result: ReadyResult) => void;
  ready: (result: ReadyResult) => void;
  never: (info: Readonly<{ route: string; seq: number; pending: readonly string[] }>) => void;
  state: (state: Exclude<ScreenOutcome, "never">) => void;
  remoteFailed: (label: string, detail: FailureDetail) => void;
}>;

/** What a screen's composables see (provided by ScreenScope). */
export type ScreenScope = Readonly<{
  begin: (label: string) => (outcome: ReadOutcome, detail?: FailureDetail) => void;
  beginFrame: (label: string) => (outcome: FrameOutcome) => void;
  /**
   * The screen shows data as stale (a failed refresh, a silent push). Ready itself is unaffected.
   * Counted: returns the release (idempotent); the mark is stale until every hold is released.
   */
  markStale: () => () => void;
}>;

export type RouteInfo = Readonly<{ name: string; key: string; isPublic: boolean }>;

type Token = { label: string; kind: "read" | "frame" };

type Epoch = {
  seq: number;
  route: string;
  start: number;
  cold: boolean;
  isPublic: boolean;
  restMs: number | null;
  readyAt: number | null;
  restStreak: number;
  readyStreak: number;
  restPending: boolean;
  readyPending: boolean;
  failed: boolean;
  stale: boolean;
  /** Open `markStale` holds. */
  holds: number;
  remotes: number;
  frames: number;
  lastRemote: string | null;
  cancelNever: () => void;
};

export function createTracker(clock: Clock, marks: Marks) {
  let epoch: Epoch | null = null;
  let seq = 0;
  let first = true;
  let pendingStart: number | null = null;
  let current: { name: string; key: string } | null = null;
  let shellReady = false;
  let shellReadyAt = 0;
  let mounted = 0;
  let connection: Connection = "connecting";
  let frameQueued = false;
  const tokens = new Set<Token>();

  const count = (kind: Token["kind"]) => [...tokens].filter((t) => t.kind === kind).length;
  const labels = () => [...new Set([...tokens].map((t) => t.label))].sort();

  const restOk = (e: Epoch) => (e.isPublic || shellReady) && mounted > 0 && count("read") === 0;
  const readyOk = (e: Epoch) => restOk(e) && (count("frame") === 0 || connection === "offline");

  function stateOf(e: Epoch): Exclude<ScreenOutcome, "never"> {
    if (e.failed) return "degraded";
    return e.stale || e.holds > 0 ? "stale" : "nominal";
  }

  function result(e: Epoch, end: number): ReadyResult {
    return {
      route: e.route,
      seq: e.seq,
      cold: e.cold,
      start: e.start,
      end,
      state: stateOf(e),
      remotes: e.remotes,
      frames: e.frames,
      lastRemote: e.lastRemote,
      bootMs: e.cold ? shellReadyAt : null,
      restMs: e.restMs,
    };
  }

  function evaluate() {
    const e = epoch;
    if (!e || (e.restMs !== null && e.readyAt !== null)) return;
    if (!restOk(e)) e.restStreak = 0;
    if (!readyOk(e)) e.readyStreak = 0;
    if (frameQueued || !(restOk(e) || readyOk(e))) return;
    frameQueued = true;
    clock.frame(() => onFrame(e));
  }

  function onFrame(e: Epoch) {
    frameQueued = false;
    if (epoch !== e) return;
    e.restStreak = restOk(e) && e.restMs === null ? e.restStreak + 1 : e.restStreak;
    e.readyStreak = readyOk(e) && e.readyAt === null ? e.readyStreak + 1 : e.readyStreak;
    if (!restOk(e)) e.restStreak = 0;
    if (!readyOk(e)) e.readyStreak = 0;
    if (e.restStreak >= 2 && e.restMs === null && !e.restPending) {
      e.restPending = true;
      clock.macrotask(() => finishRest(e));
    }
    if (e.readyStreak >= 2 && e.readyAt === null && !e.readyPending) {
      e.readyPending = true;
      clock.macrotask(() => finishReady(e));
    }
    const waiting =
      (e.restMs === null && !e.restPending) || (e.readyAt === null && !e.readyPending);
    if (waiting && (restOk(e) || readyOk(e))) evaluate();
  }

  function finishRest(e: Epoch) {
    e.restPending = false;
    if (epoch !== e || e.restMs !== null) return;
    if (!restOk(e)) {
      e.restStreak = 0;
      evaluate();
      return;
    }
    const end = clock.now();
    e.restMs = Math.round(end - e.start);
    marks.rest(result(e, end));
  }

  function finishReady(e: Epoch) {
    e.readyPending = false;
    if (epoch !== e || e.readyAt !== null) return;
    if (!readyOk(e)) {
      e.readyStreak = 0;
      evaluate();
      return;
    }
    if (count("frame") > 0 && connection === "offline") e.stale = true;
    finishRest(e);
    e.restPending = false;
    const end = clock.now();
    e.readyAt = end;
    e.cancelNever();
    marks.ready(result(e, end));
  }

  function openEpoch(route: RouteInfo, start: number, cold: boolean) {
    epoch?.cancelNever();
    seq += 1;
    frameQueued = false;
    const e: Epoch = {
      seq,
      route: route.name,
      start,
      cold,
      isPublic: route.isPublic,
      restMs: null,
      readyAt: null,
      restStreak: 0,
      readyStreak: 0,
      restPending: false,
      readyPending: false,
      failed: false,
      stale: false,
      holds: 0,
      remotes: count("read"),
      frames: count("frame"),
      lastRemote: null,
      cancelNever: () => undefined,
    };
    epoch = e;
    marks.epochStart({ seq, route: route.name });
    e.cancelNever = clock.after(NEVER_READY_MS, () => {
      if (epoch === e && e.readyAt === null)
        marks.never({
          route: e.route,
          seq: e.seq,
          pending: [
            ...(e.isPublic || shellReady ? [] : ["shell"]),
            ...(mounted > 0 ? [] : ["screen-region"]),
            ...labels(),
          ],
        });
    });
    evaluate();
  }

  const scope: ScreenScope = {
    begin(label) {
      const token: Token = { label, kind: "read" };
      tokens.add(token);
      const e = epoch;
      if (e && e.readyAt === null) e.remotes += 1;
      evaluate();
      return (outcome, detail) => {
        if (!tokens.delete(token)) return;
        if (outcome === "failed") {
          marks.remoteFailed(label, detail ?? { kind: "unavailable", status: 0 });
          if (e && epoch === e && e.readyAt === null) e.failed = true;
        }
        if (e && epoch === e && outcome !== "cancelled") e.lastRemote = label;
        evaluate();
      };
    },
    beginFrame(label) {
      const token: Token = { label, kind: "frame" };
      tokens.add(token);
      const e = epoch;
      if (e && e.readyAt === null) e.frames += 1;
      evaluate();
      return (outcome) => {
        if (!tokens.delete(token)) return;
        if (outcome === "malformed" && e && epoch === e && e.readyAt === null) e.failed = true;
        evaluate();
      };
    },
    markStale() {
      const e = epoch;
      if (!e) return () => undefined;
      e.holds += 1;
      if (e.readyAt !== null) marks.state(stateOf(e));
      let released = false;
      return () => {
        if (released) return;
        released = true;
        e.holds -= 1;
        if (epoch === e && e.readyAt !== null) marks.state(stateOf(e));
      };
    },
  };

  return {
    /** `router.beforeEach`: only the first of a redirect chain takes the clock. */
    navigationStart() {
      if (pendingStart !== null) return;
      pendingStart = first ? 0 : clock.now();
      marks.navStart();
    },
    /** `router.afterEach` without a failure. A change of query or hash alone opens no epoch. */
    navigationDone(route: RouteInfo) {
      const start = pendingStart ?? clock.now();
      pendingStart = null;
      if (current?.key === route.key && current.name === route.name) return;
      current = { name: route.name, key: route.key };
      const cold = first;
      first = false;
      openEpoch(route, start, cold);
    },
    /** A failed or cancelled navigation, or a router error. */
    navigationFailed() {
      pendingStart = null;
    },
    setShellReady(ready: boolean) {
      shellReady = ready;
      if (ready) shellReadyAt = Math.round(clock.now());
      evaluate();
    },
    scopeMounted(): () => void {
      mounted += 1;
      evaluate();
      return () => {
        mounted -= 1;
        evaluate();
      };
    },
    setConnection(next: Connection) {
      connection = next;
      if (next === "offline" && epoch && epoch.readyAt === null && count("frame") > 0)
        epoch.stale = true;
      evaluate();
    },
    scope,
    /**
     * True when no screen is waiting to be ready: before the first navigation, or after the current
     * screen's ready mark. Live refetches wait for it, so they never start inside a load (QA-12501).
     */
    settled: () => epoch === null || epoch.readyAt !== null,
    /** For diagnostics: what the screen is still waiting for. */
    pending: labels,
  };
}

export type ScreenTracker = ReturnType<typeof createTracker>;

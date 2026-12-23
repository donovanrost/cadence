import { emitRemoteFailed, emitScreen } from "../sink.ts";
import type { Marks, ReadyResult } from "./tracker.ts";

/**
 * Publishes the tracker's results where tests and tools read them (always on, in every build; only
 * route names and numbers, nothing leaves the browser except through the sink):
 *
 * - `<body>`: `data-screen-ready="<route>"`, `data-screen-state` (`nominal | degraded | stale`,
 *   or `never` after 15 s), `data-screen-ms`, `data-screen-seq` (set when a navigation opens an
 *   epoch, so a test can wait for the next one), and `data-screen-pending` (never ready: the
 *   components and channels still waited for, comma separated).
 * - Performance timeline: marks `nav-start`, `screen-ready:<route>`, `screen-rest:<route>` and
 *   measures `screen:<route>` (nav start to ready), `screen-rest:<route>`; `detail` carries
 *   `{state, remotes, frames, lastRemote, cold, seq}`.
 * - `window.__cadenceScreenPending()`: the pending list on demand.
 */

const READY_ATTRIBUTES = ["data-screen-ready", "data-screen-state", "data-screen-ms"] as const;

type PerfLike = Pick<Performance, "mark" | "measure">;

function detailOf(r: ReadyResult) {
  return {
    state: r.state,
    remotes: r.remotes,
    frames: r.frames,
    lastRemote: r.lastRemote,
    cold: r.cold,
    seq: r.seq,
  };
}

export function createMarks(
  body: HTMLElement,
  perf: PerfLike,
  warn: (message: string, pending: readonly string[]) => void,
  pending: () => readonly string[],
): Marks {
  const timeline = (mark: string, measure: string, r: ReadyResult) => {
    try {
      const detail = detailOf(r);
      perf.mark(mark, { startTime: r.end, detail });
      perf.measure(measure, { start: r.start, end: r.end, detail });
    } catch {
      // A browser without the User Timing level 3 options: the DOM mark still works.
    }
  };
  Reflect.set(window, "__cadenceScreenPending", pending);
  return {
    navStart() {
      try {
        perf.mark("nav-start");
      } catch {
        // see timeline()
      }
    },
    epochStart({ seq }) {
      for (const name of READY_ATTRIBUTES) body.removeAttribute(name);
      body.removeAttribute("data-screen-pending");
      body.setAttribute("data-screen-seq", String(seq));
    },
    rest(r) {
      timeline(`screen-rest:${r.route}`, `screen-rest:${r.route}`, r);
    },
    ready(r) {
      body.setAttribute("data-screen-ready", r.route);
      body.setAttribute("data-screen-state", r.state);
      body.setAttribute("data-screen-ms", String(Math.round(r.end - r.start)));
      body.removeAttribute("data-screen-pending");
      timeline(`screen-ready:${r.route}`, `screen:${r.route}`, r);
      emitScreen({
        route: r.route,
        seq: r.seq,
        readyMs: Math.round(r.end - r.start),
        restMs: r.restMs,
        bootMs: r.bootMs,
        remotes: r.remotes,
        frames: r.frames,
        state: r.state,
        cold: r.cold,
        lastRemote: r.lastRemote,
        pending: [],
      });
    },
    never({ route, seq, pending: names }) {
      body.setAttribute("data-screen-state", "never");
      body.setAttribute("data-screen-pending", names.join(","));
      warn(`screen not ready after 15 s: ${route}`, names);
      emitScreen({
        route,
        seq,
        readyMs: null,
        restMs: null,
        bootMs: null,
        remotes: 0,
        frames: 0,
        state: "never",
        cold: false,
        lastRemote: null,
        pending: names,
      });
    },
    state(state) {
      body.setAttribute("data-screen-state", state);
    },
    remoteFailed(label, detail) {
      emitRemoteFailed({ label, ...detail });
    },
  };
}

import type { Router } from "vue-router";
import { createMarks } from "./marks.ts";
import { setActiveScreenTracker } from "./scope.ts";
import { createTracker, type Clock, type ScreenTracker } from "./tracker.ts";

/** Real time. A hidden tab produces no frames, so it falls back to a timer rather than never being ready. */
const browserClock: Clock = {
  now: () => performance.now(),
  frame: (callback) => {
    if (document.visibilityState === "hidden") setTimeout(callback, 16);
    else requestAnimationFrame(() => callback());
  },
  macrotask: (callback) => {
    const channel = new MessageChannel();
    channel.port1.onmessage = () => {
      channel.port1.close();
      callback();
    };
    channel.port2.postMessage(null);
  },
  after: (ms, callback) => {
    const timer = setTimeout(callback, ms);
    return () => clearTimeout(timer);
  },
};

/**
 * Wires the tracker to the router before the first navigation (so a cold start is timed from the
 * page's origin). `beforeEach` runs for every navigation, a `popstate` (back/forward) included.
 */
export function installScreenTracking(router: Router): ScreenTracker {
  const holder: { tracker: ScreenTracker | null } = { tracker: null };
  const marks = createMarks(
    document.body,
    performance,
    (message, pending) => console.warn(message, pending),
    () => holder.tracker?.pending() ?? [],
  );
  const t = createTracker(browserClock, marks);
  holder.tracker = t;
  setActiveScreenTracker(t);
  router.beforeEach(() => {
    t.navigationStart();
  });
  router.afterEach((to, _from, failure) => {
    if (failure) {
      t.navigationFailed();
      return;
    }
    t.navigationDone({
      name: typeof to.name === "string" ? to.name : "unknown",
      key: JSON.stringify(to.params),
      isPublic: to.meta.public === true,
    });
  });
  router.onError(() => t.navigationFailed());
  return t;
}

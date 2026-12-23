import type { Faro } from "@grafana/faro-web-sdk";

/**
 * Long tasks (QA-1401). The Faro SDK has no long-task instrumentation, so this observes the
 * browser's `longtask` entries (a main-thread task over 50 ms) and pushes one `longtask` event per
 * entry: the duration in whole milliseconds, nothing else. Faro stamps the event with the current
 * view, so F3's panel counts them per view. Returns the stop function; a browser without the
 * entry type observes nothing.
 */
export function observeLongTasks(api: Pick<Faro["api"], "pushEvent">): () => void {
  if (typeof PerformanceObserver === "undefined") return () => undefined;
  const supported = PerformanceObserver.supportedEntryTypes ?? [];
  if (!supported.includes("longtask")) return () => undefined;
  const observer = new PerformanceObserver((list) => {
    for (const entry of list.getEntries()) {
      api.pushEvent("longtask", { duration_ms: String(Math.round(entry.duration)) });
    }
  });
  observer.observe({ type: "longtask" });
  return () => observer.disconnect();
}

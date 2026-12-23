import type { Page } from "@playwright/test";
import type { ProbeState } from "./probe.ts";

/**
 * What the crawler reads from the page after a screen is ready (D1 section 4). The names of the
 * console's marks live here and nowhere else in the crawler: `screen:<route>` and
 * `screen-rest:<route>` measures (F2a), the probe's own observers (probe.ts) as the cross-check.
 */

/** One `/api/v1` Resource Timing entry of the load's window (ms on the page's clock). */
export type ApiEntry = Readonly<{
  /** Path and query, no origin. */
  name: string;
  /** Nth entry with this name in the page's whole buffer: joins it to the Nth response seen. */
  occurrence: number;
  start: number;
  responseStart: number;
  responseEnd: number;
  wireBytes: number;
  decodedBytes: number;
  status: number;
}>;

export type LoadReading = Readonly<{
  route: string;
  state: string;
  /** Window of the load on the page's clock: nav-start (or the time origin) to ready. */
  windowStart: number;
  windowEnd: number;
  readyMs: number;
  restMs: number | null;
  bootMs: number | null;
  longTasks: Readonly<{ max: number; count: number; tbt: number }>;
  cls: number;
  shiftSources: string[];
  /** `|probe's MutationObserver - the console's mark|`, ms; null when the probe saw no ready. */
  markDriftMs: number | null;
  bufferFull: boolean;
  faro: boolean;
  api: readonly ApiEntry[];
  assets: Readonly<{ count: number; wireBytes: number }>;
  /** Visible `Loading...` statuses left in `main` at ready (P1's backstop). */
  loadingText: readonly string[];
}>;

/** Runs in the page. No closures: it is serialised. */
function readInPage(arg: { route: string; cold: boolean }) {
  const probe = Reflect.get(window, "__crawl") as ProbeState | undefined;
  const measures = performance.getEntriesByName(`screen:${arg.route}`, "measure");
  const measure = measures[measures.length - 1];
  if (measure === undefined) return null;
  const rests = performance.getEntriesByName(`screen-rest:${arg.route}`, "measure");
  const rest = rests[rests.length - 1];
  const windowStart = measure.startTime;
  const windowEnd = measure.startTime + measure.duration;
  const inWindow = (at: number) => at >= windowStart - 1 && at <= windowEnd;
  const tasks = (probe?.tasks ?? []).filter((t) => inWindow(t.start));
  const seen = new Map<string, number>();
  const api: ApiEntry[] = [];
  let assetCount = 0;
  let assetBytes = 0;
  for (const entry of performance.getEntriesByType("resource") as PerformanceResourceTiming[]) {
    const url = new URL(entry.name);
    const name = url.pathname + url.search;
    const occurrence = seen.get(name) ?? 0;
    seen.set(name, occurrence + 1);
    if (!inWindow(entry.startTime) || url.origin !== location.origin) continue;
    if (url.pathname.startsWith("/api/v1/"))
      api.push({
        name,
        occurrence,
        start: entry.startTime,
        responseStart: entry.responseStart,
        responseEnd: entry.responseEnd,
        wireBytes: entry.encodedBodySize,
        decodedBytes: entry.decodedBodySize,
        status: entry.responseStatus,
      });
    else {
      assetCount += 1;
      assetBytes += entry.encodedBodySize;
    }
  }
  const ready = (probe?.readyAt ?? []).filter((r) => r.route === arg.route);
  const lastReady = ready[ready.length - 1];
  // Only what is rendered: a closed `<dialog>` (a sheet nobody opened) is display:none, where
  // `innerText` still returns the text of its idle "Loading..." status (BUG-AU2-1).
  const loading = [...document.querySelectorAll('main [role="status"]')]
    .filter((el) => el.checkVisibility({ visibilityProperty: true }))
    .map((el) => (el as HTMLElement).innerText.trim())
    .filter((text) => text.startsWith("Loading"));
  return {
    route: arg.route,
    state: document.body.dataset["screenState"] ?? "",
    windowStart,
    windowEnd,
    readyMs: measure.duration,
    restMs: rest === undefined ? null : rest.duration,
    bootMs: arg.cold && probe?.shellAt != null ? probe.shellAt : null,
    longTasks: {
      max: tasks.reduce((m, t) => Math.max(m, t.duration), 0),
      count: tasks.length,
      tbt: tasks.reduce((sum, t) => sum + Math.max(0, t.duration - 50), 0),
    },
    cls: (probe?.shifts ?? []).filter((s) => inWindow(s.start)).reduce((n, s) => n + s.value, 0),
    shiftSources: [
      ...new Set((probe?.shifts ?? []).filter((s) => inWindow(s.start)).flatMap((s) => s.sources)),
    ].slice(0, 8),
    markDriftMs: lastReady === undefined ? null : Math.abs(lastReady.at - windowEnd),
    bufferFull: probe?.bufferFull ?? false,
    faro: probe?.faro ?? false,
    api,
    assets: { count: assetCount, wireBytes: assetBytes },
    loadingText: loading,
  } satisfies LoadReading;
}

/**
 * Reads the load that just reached `route`'s ready mark. `cold` is the first load of the document
 * (its window starts at the time origin, and the boot time counts).
 */
export async function readLoad(
  page: Page,
  route: string,
  cold: boolean,
): Promise<LoadReading | null> {
  return page.evaluate(readInPage, { route, cold });
}

/** `readyAt`'s ms are rounded in the report: the page's clock has microseconds. */
export const round = (ms: number): number => Math.round(ms);

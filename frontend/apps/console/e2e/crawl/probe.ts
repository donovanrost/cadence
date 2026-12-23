/**
 * The in-page probe (D1 section 5.3): one init script, installed with `context.addInitScript`, a few
 * observers and no timers. It keeps what the browser reports on `window.__crawl` so the crawler reads
 * everything with one `evaluate` per load. Faro, when on, is a separate and labelled run.
 *
 * The function is serialised by Playwright: it must not close over anything.
 */
export type ProbeState = {
  tasks: { start: number; duration: number }[];
  shifts: { start: number; value: number; sources: string[] }[];
  events: { name: string; start: number; duration: number; interactionId: number }[];
  /** `performance.now()` when `body[data-shell-ready]` was set (the independent boot time). */
  shellAt: number | null;
  /** Every time `body[data-screen-ready]` was set: the cross-check of the console's own mark. */
  readyAt: { at: number; route: string }[];
  bufferFull: boolean;
  /** Channel joins the page sent are counted from the Playwright side; this is Faro's presence. */
  faro: boolean;
};

export function installProbe(): void {
  if (Reflect.get(window, "__crawl") !== undefined) return;
  const state: ProbeState = {
    tasks: [],
    shifts: [],
    events: [],
    shellAt: null,
    readyAt: [],
    bufferFull: false,
    faro: false,
  };
  Reflect.set(window, "__crawl", state);
  try {
    performance.setResourceTimingBufferSize(2000);
    performance.addEventListener("resourcetimingbufferfull", () => {
      state.bufferFull = true;
    });
  } catch {
    // Resource Timing is always there in Chromium; an old engine records less, never fails.
  }
  const observe = (type: string, onEntry: (entry: PerformanceEntry) => void, extra = {}) => {
    try {
      new PerformanceObserver((list) => list.getEntries().forEach(onEntry)).observe({
        type,
        buffered: true,
        ...extra,
      } as PerformanceObserverInit);
    } catch {
      // The entry type is not supported here: the reading stays empty.
    }
  };
  observe("longtask", (e) => state.tasks.push({ start: e.startTime, duration: e.duration }));
  observe("layout-shift", (e) => {
    const shift = e as PerformanceEntry & {
      value: number;
      hadRecentInput: boolean;
      sources?: {
        node: Node | null;
        previousRect: DOMRectReadOnly;
        currentRect: DOMRectReadOnly;
      }[];
    };
    if (shift.hadRecentInput) return;
    // Which element moved: a selector-like name and the box before and after (AU2).
    const box = (r: DOMRectReadOnly) =>
      `${String(Math.round(r.x))},${String(Math.round(r.y))} ${String(Math.round(r.width))}x${String(Math.round(r.height))}`;
    const describe = (node: Node | null): string => {
      const el = node instanceof Element ? node : (node?.parentElement ?? null);
      if (el === null) return "(removed)";
      const hint = el.getAttribute("data-testid") ?? el.getAttribute("aria-label") ?? "";
      const cls = typeof el.className === "string" ? el.className.trim().split(/\s+/)[0] : "";
      return `${el.tagName.toLowerCase()}${el.id ? `#${el.id}` : ""}${cls ? `.${cls}` : ""}${hint ? `[${hint.slice(0, 40)}]` : ""}`;
    };
    const sources = (shift.sources ?? [])
      .slice(0, 4)
      .map((s) => `${describe(s.node)} ${box(s.previousRect)} -> ${box(s.currentRect)}`);
    state.shifts.push({ start: e.startTime, value: shift.value, sources });
  });
  observe(
    "event",
    (e) => {
      const t = e as PerformanceEntry & { interactionId?: number };
      state.events.push({
        name: e.name,
        start: e.startTime,
        duration: e.duration,
        interactionId: t.interactionId ?? 0,
      });
    },
    { durationThreshold: 16 },
  );
  // The document is the one node that exists when an init script runs; the body's attributes
  // are seen through it.
  new MutationObserver((records) => {
    for (const record of records) {
      const target = record.target as HTMLElement;
      if (record.attributeName === "data-shell-ready" && target.hasAttribute("data-shell-ready"))
        state.shellAt ??= performance.now();
      if (record.attributeName === "data-screen-ready") {
        const route = target.getAttribute("data-screen-ready");
        if (route !== null) state.readyAt.push({ at: performance.now(), route });
      }
    }
  }).observe(document, {
    subtree: true,
    attributes: true,
    attributeFilter: ["data-shell-ready", "data-screen-ready"],
  });
  state.faro = "faro" in window;
}

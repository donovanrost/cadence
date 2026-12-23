import { expect, type CDPSession, type Page } from "@playwright/test";
import { probeStop, type ProbedStop } from "./probe-stop.ts";

/** Tab presses sent before the probes are read back. */
const BATCH = 15;

/** The dev-only Tidewave toolbar: not in production builds; it covers the 390 tab bar in dev. */
export const DEV_ONLY = ["#tidewave-toolbar"] as const;

/** One Tab stop, as the page saw it. */
export interface TabStop {
  readonly index: number;
  readonly tag: string;
  readonly role: string | null;
  readonly name: string;
  /** The landmark the stop sits in: "main", "navigation 'Mission'", …, or "" outside any. */
  readonly landmark: string;
  readonly problems: readonly string[];
}

interface KeyboardPassOptions {
  /** Selectors whose stops are skipped (default: the dev-only toolbar). */
  readonly exclude?: readonly string[];
  /** Give up after this many stops (qa's run 2: 120). */
  readonly maxStops?: number;
}

/**
 * qa's run-2 keyboard pass (a11y checklist B1, plus §6's visible focus), read-only: it only presses
 * Tab. Checks one h1 and one <main>, no sideways scroll, then Tabs from the top until focus leaves
 * the page or wraps. Each stop must be visible, not aria-hidden, not covered by something else
 * (`elementFromPoint`), and show a focus indicator; focus must never stick on one element, and Tab
 * must visit each landmark in one run (reading order: rail, top bar, main…, never back).
 * Returns the stops, so a spec can assert its own order on top.
 */
export async function expectKeyboardPass(
  page: Page,
  options: KeyboardPassOptions = {},
): Promise<readonly TabStop[]> {
  const exclude = [...(options.exclude ?? DEV_ONLY)];
  const maxStops = options.maxStops ?? 120;

  await expect(page.locator("h1"), "one h1").toHaveCount(1);
  await expect(page.locator("main, [role=main]"), "one main landmark").toHaveCount(1);
  const sideways = await page.evaluate(
    () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
  );
  expect(sideways, "page scrolls sideways by (px)").toBeLessThanOrEqual(1);

  // Start from the top of the document, as a person arriving on the page would.
  await page.evaluate(() => {
    const active = document.activeElement;
    if (active instanceof HTMLElement) active.blur();
    window.scrollTo(0, 0);
  });

  // Each Tab press costs a round trip to the browser, and so did each probe after it. The page now
  // probes itself on the Tab key's keyup (the focus has moved by then, and the browser has scrolled
  // it into view), pressing runs in batches, and one read brings the probes back. The checks are
  // the same, and they run over the probes in order: a batch may press past the end of the walk
  // (a wrap, a stuck focus, or focus leaving the page); the extra presses only move focus.
  await page.evaluate(`(() => {
    const probe = ${probeStop.toString()};
    const skip = ${JSON.stringify(exclude)};
    if (window.__tabListener) window.removeEventListener("keyup", window.__tabListener, true);
    window.__tabProbes = [];
    window.__tabListener = (event) => {
      if (event.key === "Tab") window.__tabProbes.push(probe(skip));
    };
    window.addEventListener("keyup", window.__tabListener, true);
  })()`);

  const cdp = await page.context().newCDPSession(page);
  const stops: TabStop[] = [];
  let previous: string | null = null;
  let first: string | null = null;
  let pressed = 0;
  let seen = 0;
  walk: while (pressed < maxStops) {
    const batch = Math.min(BATCH, maxStops - pressed);
    await pressTab(cdp, batch);
    pressed += batch;
    const probes = await page.evaluate<(ProbedStop | null)[]>("window.__tabProbes ?? []");
    for (; seen < probes.length; seen++) {
      const stop = probes[seen] ?? null;
      if (stop === null) break walk; // focus left the page (browser chrome) or sits on <body>
      if (stop.excluded) continue;
      if (stop.key === first) break walk; // wrapped around
      first ??= stop.key;
      const problems = [...stop.problems];
      if (stop.key === previous) problems.push("focus stuck: Tab didn't move");
      previous = stop.key;
      const { key: _key, excluded: _excluded, ...rest } = stop;
      stops.push({ ...rest, index: seen, problems });
      if (problems.includes("focus stuck: Tab didn't move")) break walk;
    }
  }

  await cdp.detach();

  const report = stops
    .filter((s) => s.problems.length > 0)
    .map(
      (s) =>
        `#${s.index} ${s.tag}${s.role ? `[${s.role}]` : ""} "${s.name}": ${s.problems.join("; ")}`,
    );
  expect(report, "keyboard pass: stops with problems").toEqual([]);
  expect(landmarkRevisits(stops), "keyboard pass: Tab returns to a landmark it left").toEqual([]);
  return stops;
}

/**
 * `count` Tab presses sent down the DevTools session without waiting for each one's answer: the
 * browser handles a session's input events in the order they arrive, so the focus moves and the
 * keyup probes run exactly as with `keyboard.press`, minus two round trips per press.
 */
async function pressTab(cdp: CDPSession, count: number): Promise<void> {
  const key = { key: "Tab", code: "Tab", windowsVirtualKeyCode: 9 } as const;
  const sends: Promise<unknown>[] = [];
  for (let n = 0; n < count; n++) {
    sends.push(cdp.send("Input.dispatchKeyEvent", { type: "rawKeyDown", ...key }));
    sends.push(cdp.send("Input.dispatchKeyEvent", { type: "keyUp", ...key }));
  }
  await Promise.all(sends);
}

/** Landmarks Tab comes back to after leaving them, e.g. main → navigation → main. */
export function landmarkRevisits(stops: readonly Pick<TabStop, "landmark">[]): string[] {
  const runs: string[] = [];
  for (const { landmark } of stops) if (runs.at(-1) !== landmark) runs.push(landmark);
  return runs.filter((landmark, i) => runs.indexOf(landmark) !== i);
}

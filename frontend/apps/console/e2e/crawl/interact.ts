import type { Page } from "@playwright/test";
import type { ProbeState } from "./probe.ts";
import type { InpResult } from "./record.ts";

/**
 * The scripted interactions (D1 section 5.5): P1's minimal set, run once after the last warm load so
 * they never touch a timed window, each guarded by "control present". INP (lab) is the largest
 * duration among the Event Timing entries of those interactions: with at most four it is the worst
 * scripted one. The lab number is not the field INP; Faro's is the cross-check (P1 open question 12).
 */
const PALETTE = { name: "Search and run commands" } as const;

/** Two animation frames: Event Timing reports an interaction after the next paint. No timer. */
const painted = (page: Page) =>
  page.evaluate(
    () =>
      new Promise<void>((done) => requestAnimationFrame(() => requestAnimationFrame(() => done()))),
  );

export async function runInteractions(page: Page): Promise<InpResult> {
  const ran: string[] = [];
  const skipped: string[] = [];
  const since = await page.evaluate(() => performance.now());
  const step = async (name: string, present: boolean, act: () => Promise<void>) => {
    if (!present) {
      skipped.push(name);
      return;
    }
    try {
      await act();
      await painted(page);
      ran.push(name);
    } catch {
      // A control that went away mid-interaction is a skipped step, not a failed visit.
      skipped.push(name);
    }
  };

  await step("palette", true, async () => {
    await page.keyboard.press("Control+k");
    await page.getByRole("dialog", PALETTE).waitFor({ timeout: 2_000 });
    await painted(page);
    await page.keyboard.press("Escape");
  });
  const sort = page.locator('main th button, main [role="columnheader"] button').first();
  await step("sort", (await sort.count()) > 0, () => sort.click({ timeout: 2_000 }));
  const filter = page.locator('main input[type="search"], main [role="combobox"]').first();
  await step("filter", (await filter.count()) > 0, async () => {
    await filter.focus({ timeout: 2_000 });
    await page.keyboard.type("a");
    await painted(page);
    await page.keyboard.press("Backspace");
  });
  // Last: it navigates. Only the click's own Event Timing entry is read, not the destination.
  const link = page.locator("main table tbody tr a[href]").first();
  await step("open-row", (await link.count()) > 0, () =>
    link.click({ timeout: 2_000, noWaitAfter: true }),
  );

  const worst = await page
    .evaluate((from) => {
      const probe = Reflect.get(window, "__crawl") as ProbeState | undefined;
      const durations = (probe?.events ?? [])
        .filter((e) => e.interactionId > 0 && e.start >= from)
        .map((e) => e.duration);
      return durations.length === 0 ? null : Math.max(...durations);
    }, since)
    // The row click navigated and the page is gone: no reading, never a failed visit.
    .catch(() => null);
  return { ms: worst, ran, skipped };
}

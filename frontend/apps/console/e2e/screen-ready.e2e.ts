import { missionPath, openConsole } from "./support/console.ts";
import { expect, test } from "./support/fixtures.ts";
import { readScreenSeq, waitForScreen } from "./support/screen.ts";

// The screen-ready mark (qa F2a): parallel-safe, stages nothing, asserts no duration.
test("waitForScreen sees a cold load, then a warm navigation, and the mark's measures", async ({
  page,
}) => {
  await openConsole(page, missionPath("fleet"));
  const fleet = await waitForScreen(page, "ops.fleet");
  expect(fleet.state).toBe("nominal");
  await expect(page.locator("body")).toHaveAttribute("data-screen-ready", "ops.fleet");

  const seq = await readScreenSeq(page);
  await page.getByRole("navigation", { name: "Ops" }).getByRole("link", { name: "Now" }).click();
  const now = await waitForScreen(page, "ops.now", { after: seq });
  expect(now.seq).toBeGreaterThan(fleet.seq);
  expect(now.route).toBe("ops.now");

  const entries = await page.evaluate(() => ({
    cold: performance.getEntriesByName("screen:ops.fleet", "measure").length,
    warm: performance.getEntriesByName("screen:ops.now", "measure").length,
    marks: performance.getEntriesByName("screen-ready:ops.now", "mark").length,
    rest: performance.getEntriesByName("screen-rest:ops.now", "measure").length,
    navStart: performance.getEntriesByName("nav-start", "mark").length,
  }));
  expect(entries).toEqual({ cold: 1, warm: 1, marks: 1, rest: 1, navStart: 2 });

  // Back navigation (popstate) is a navigation too.
  const before = await readScreenSeq(page);
  await page.goBack();
  await waitForScreen(page, "ops.fleet", { after: before });
});

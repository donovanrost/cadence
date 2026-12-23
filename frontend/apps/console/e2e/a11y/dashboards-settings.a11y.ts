import { guardReadOnly } from "../support/read-only.ts";
import { a11yPersona } from "../support/a11y-projects.ts";
import { expectAccessible } from "../support/accessibility.ts";
import { openConsole } from "../support/console.ts";
import { firstDashboardPath, holdViewRecords } from "../support/dashboards.ts";
import { expect, test } from "../support/fixtures.ts";
import { DEV_ONLY, expectKeyboardPass } from "../support/keyboard.ts";
import { ANY_STATE, readScreenSeq, waitForScreen } from "../support/screen.ts";

// qa's :4011 condition: only reads reach the server (support/read-only.ts).
test.beforeEach(({ page }) => guardReadOnly(page));

// #245 per-screen a11y pass: a dashboard's Settings, every tab the persona has (an author:
// General, Sharing, Activity, Diagnostics; anyone else: Activity and Diagnostics). Read-only:
// each tab is loaded and Tabbed; no confirm is opened past its Cancel. One test per tab (T2: a
// single test that looped the four tabs took 7.9 s, over the a11y budget).
let path: string | null = null;

/** The tabs in the order the screen shows them, and who has them. */
const TABS = [
  { name: "General", author: true },
  { name: "Sharing", author: true },
  { name: "Activity", author: false },
  { name: "Diagnostics", author: false },
] as const;

test.describe("Dashboard settings · a11y", () => {
  test.beforeEach(({ page }) => holdViewRecords(page));

  for (const tab of TABS) {
    test(`${tab.name} tab: axe, one h1, landmarks and the keyboard pass`, async ({
      page,
    }, info) => {
      path ??= await firstDashboardPath(page);
      if (path === null) return test.skip(true, "no dashboard on this mission");
      await openConsole(page, `${path}/settings`, "domcontentloaded");
      await waitForScreen(page, undefined, ANY_STATE);
      const named = page
        .getByRole("navigation", { name: "Settings sections" })
        .getByRole("link", { name: tab.name, exact: true });
      // An organization admin has every tab, and every member has the two that are not an author's.
      if ((await named.count()) === 0 && a11yPersona(info) !== "admin" && tab.author)
        return test.skip(true, `${tab.name} is an author's tab; this member is not one`);
      await expect(named, `the ${tab.name} tab is shown`).toHaveCount(1);
      const href = (await named.first().getAttribute("href")) ?? "";
      if (new URL(href, page.url()).pathname !== new URL(page.url()).pathname) {
        // The tab is a router link: follow it as a person does, without loading the console again.
        const after = await readScreenSeq(page);
        await named.first().click();
        await waitForScreen(page, undefined, { ...ANY_STATE, after });
      }
      await expectAccessible(page, { exclude: DEV_ONLY });
      await expectKeyboardPass(page);
    });
  }
});

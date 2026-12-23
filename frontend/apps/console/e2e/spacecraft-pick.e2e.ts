import type { Page } from "@playwright/test";
import { missionPath, openConsole } from "./support/console.ts";
import { DEMO } from "./support/env.ts";
import { expect, test } from "./support/fixtures.ts";
import { waitForScreen } from "./support/screen.ts";

// R50c: a screen asks the server for the spacecraft it names, never the fleet. Three journeys on the
// seeded mission (read-only, parallel; no setup beyond the persona's saved session): a picker that
// searches (Protocol), Compose's explicit target, and the detail screen's reads by SCID.

/** The mission's `/fleet` paths every request touched, as `<path>?<query>` after the mission. */
function trackFleetReads(page: Page): string[] {
  const seen: string[] = [];
  const prefix = `/api/v1/missions/${DEMO.missionId}`;
  page.on("request", (request) => {
    const url = new URL(request.url());
    if (url.pathname.startsWith(`${prefix}/fleet`) || url.pathname.includes("/spacecraft/names"))
      seen.push(`${url.pathname.slice(prefix.length)}${url.search}`);
  });
  return seen;
}

test.describe("Spacecraft pickers search the server (R50c)", () => {
  test("Protocol's filter: type, pick, clear, and a reload shows the name", async ({ page }) => {
    const seen = trackFleetReads(page);
    await openConsole(page, missionPath("telemetry/protocol"));
    await waitForScreen(page, "ops.protocol");
    const picker = page.getByRole("combobox", { name: "Spacecraft" });
    await picker.fill("312");
    await page.getByRole("option", { name: /EARENDIL-312/ }).click();
    await expect(page).toHaveURL(/[?&]spacecraft=/);
    await expect(picker).toHaveValue(/EARENDIL-312/);

    // The deep link names the craft after a reload: its label comes from a lookup by id.
    await page.reload();
    await expect(page.locator("body[data-shell-ready]")).toBeAttached();
    await expect(page.getByRole("combobox", { name: "Spacecraft" })).toHaveValue(/EARENDIL-312/);

    await page.getByRole("button", { name: /clear/i }).first().click();
    await expect(page).not.toHaveURL(/[?&]spacecraft=/);
    // Only searches and lookups: no fleet list or layout was read to fill the picker.
    expect(seen.filter((read) => read.startsWith("/fleet"))).toEqual([]);
    expect(seen.some((read) => read.includes("q=312"))).toBe(true);
  });

  test("Compose takes an explicit target from a search and shows its row by id", async ({
    page,
  }) => {
    const seen = trackFleetReads(page);
    await openConsole(page, missionPath("commands/new"));
    await waitForScreen(page, "ops.commands.new");
    const add = page.getByRole("combobox", { name: "Add spacecraft" });
    await add.fill("312");
    await page.getByRole("option", { name: /EARENDIL-312/ }).click();
    await expect(page.getByText("1 target", { exact: true })).toBeVisible();
    await expect(page.getByRole("button", { name: "Remove EARENDIL-312" })).toBeVisible();
    // The row behind the target came by id (a page of one), and the whole fleet was never read.
    expect(seen.some((read) => /^\/fleet\?.*ids=/.test(read))).toBe(true);
    expect(seen.filter((read) => read.startsWith("/fleet/layout"))).toEqual([]);
  });

  test("Compose targets from the matrix: a cell adds and removes a spacecraft, a plane's label picks the plane (R66)", async ({
    page,
  }) => {
    const seen = trackFleetReads(page);
    await openConsole(page, missionPath("commands/new"));
    await waitForScreen(page, "ops.commands.new");
    // Closed, the matrix reads nothing: the layout comes when it is opened.
    expect(seen.filter((read) => read.startsWith("/fleet/layout"))).toEqual([]);
    await page.getByText("Fleet matrix · click a cell to add or remove").click();
    const cells = page.locator("[data-sc]");
    await expect(cells.first()).toBeVisible();
    await cells.first().click();
    await expect(page.getByText("1 target", { exact: true })).toBeVisible();
    await cells.first().click();
    await expect(page.getByText("0 targets", { exact: true })).toBeVisible();

    await page.locator("span", { hasText: /^P01$/ }).click();
    await expect(page.getByText(/^\d+ targets$/)).not.toHaveText("0 targets");
    expect(seen.some((read) => /^\/fleet\/ids\?.*plane=1/.test(read))).toBe(true);
    expect(seen.filter((read) => read.startsWith("/fleet/layout"))).toHaveLength(1);
  });

  test("the detail screen reads the spacecraft and its alarms by SCID, in parallel", async ({
    page,
  }) => {
    const seen = trackFleetReads(page);
    const alarms: string[] = [];
    page.on("request", (request) => {
      const url = new URL(request.url());
      if (url.pathname.endsWith("/alarms")) alarms.push(url.search);
    });
    await openConsole(page, missionPath("fleet/312"));
    await expect(page.getByRole("heading", { level: 1 })).toContainText("EARENDIL-312");
    expect(seen).toContain("/fleet/spacecraft/scid%3A312");
    expect(alarms.some((query) => query.includes("spacecraft_id=scid%3A312"))).toBe(true);
    // Neither the roster nor the layout: the screen asks for one craft, and for its plane's page
    // (the sisters' ring), never the whole fleet.
    expect(
      seen.filter((read) => /^\/fleet(\/layout|\?)/.test(read) && !/[?&]plane(_of)?=/.test(read)),
    ).toEqual([]);
  });
});

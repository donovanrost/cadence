import type { Page } from "@playwright/test";
import { onPhone } from "../support/a11y-projects.ts";
import { buildCombobox, harnessPage } from "../support/combobox-harness.ts";
import { expectAccessible } from "../support/accessibility.ts";
import { expect, test } from "../support/fixtures.ts";

// R50b: the kit's ApCombobox on its own page (support/combobox-harness.ts), before any screen uses
// it. No stack and no sign-in: it checks the primitive's states with axe and the keyboard.

type Harness = {
  options: { value: string; label: string; disabled?: string }[];
  matched: number | undefined;
  status: string;
  modelValue: string;
  selectedLabel: string | undefined;
  searches: string[];
  retries: number;
};
declare global {
  interface Window {
    harness: Harness;
  }
}

const rows = [
  { value: "a", label: "AURORA-101 · SCID 101" },
  { value: "b", label: "BOREALIS-102 · SCID 102" },
  { value: "c", label: "CIRRUS-103 · SCID 103", disabled: "Retired from the fleet." },
];

async function open(page: Page) {
  const html = harnessPage(await buildCombobox());
  await page.setContent(html);
  await expect(page.getByRole("combobox", { name: "Spacecraft" })).toBeVisible();
}
const state = (page: Page, patch: Partial<Harness>) =>
  page.evaluate((next) => Object.assign(window.harness, next), patch);

// The page is the harness's own: no session is needed, so the persona's saved sign-in is not loaded.
test.use({ storageState: { cookies: [], origins: [] } });

test.describe("ApCombobox · a11y", () => {
  test.beforeEach(async ({ page }) => {
    await open(page);
    await state(page, { options: rows, matched: 312 });
  });

  test("axe is clean closed, open, chosen, searching, empty and failed", async ({ page }) => {
    const box = page.getByRole("combobox", { name: "Spacecraft" });
    await expectAccessible(page);

    await box.focus();
    await page.keyboard.press("ArrowDown");
    await expect(page.getByRole("listbox", { name: "Spacecraft" })).toBeVisible();
    await expectAccessible(page);

    await page.keyboard.press("Enter");
    await expectAccessible(page);

    await state(page, { selectedLabel: "ZEPHYR-900 · SCID 900", modelValue: "gone", options: [] });
    await page.keyboard.press("ArrowDown");
    await state(page, { status: "loading" });
    await expectAccessible(page);

    await state(page, { status: "idle", matched: 0 });
    await expectAccessible(page);

    await state(page, { status: "failed" });
    await expect(page.getByRole("alert")).toContainText("Search failed.");
    await expectAccessible(page);
  });

  test("keys move through the list with focus on the input, Enter picks, Esc closes then clears", async ({
    page,
  }) => {
    const box = page.getByRole("combobox", { name: "Spacecraft" });
    await box.focus();
    await page.keyboard.type("au");
    await expect.poll(() => page.evaluate(() => window.harness.searches)).toEqual(["a", "au"]);
    await expect(box).toHaveAttribute("aria-expanded", "true");
    await expect(page.getByRole("status")).toHaveText(
      "3 of 312 spacecraft match. Keep typing to narrow.",
    );

    await page.keyboard.press("ArrowDown");
    const second = page.getByRole("option", { name: /BOREALIS/ });
    await expect(box).toHaveAttribute(
      "aria-activedescendant",
      (await second.getAttribute("id")) ?? "",
    );
    await expect(box).toBeFocused();

    await page.keyboard.press("Enter");
    await expect(box).toHaveValue("BOREALIS-102 · SCID 102");
    await expect(box).toHaveAttribute("aria-expanded", "false");

    await page.keyboard.press("ArrowDown");
    await expect(page.getByRole("option", { name: /BOREALIS/ })).toHaveAttribute(
      "aria-selected",
      "true",
    );
    await page.keyboard.press("Escape");
    await expect(box).toHaveAttribute("aria-expanded", "false");
    await expect(box).toHaveValue("BOREALIS-102 · SCID 102");
  });

  test("a failed search is reached by Tab and retried from the keyboard", async ({ page }) => {
    const box = page.getByRole("combobox", { name: "Spacecraft" });
    await box.focus();
    await page.keyboard.press("ArrowDown");
    await state(page, { status: "failed" });
    await page.keyboard.press("Tab");
    const retry = page.getByRole("button", { name: "Retry" });
    await expect(retry).toBeFocused();
    await page.keyboard.press("Enter");
    await expect.poll(() => page.evaluate(() => window.harness.retries)).toBe(1);
  });

  test("an unknown value shows its label, never blank, and targets are big enough", async ({
    page,
  }, info) => {
    await state(page, { modelValue: "gone", selectedLabel: "ZEPHYR-900 · SCID 900", options: [] });
    const box = page.getByRole("combobox", { name: "Spacecraft" });
    await expect(box).toHaveValue("ZEPHYR-900 · SCID 900");
    await state(page, { options: rows });
    await box.focus();
    await page.keyboard.press("ArrowDown");
    const least = onPhone(info) ? 44 : 32;
    const heights = await page
      .locator('input[role="combobox"], [role="option"]')
      .evaluateAll((els) => els.map((el) => el.getBoundingClientRect().height));
    for (const height of heights) expect(height).toBeGreaterThanOrEqual(least);
    const sideways = await page.evaluate(
      () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
    );
    expect(sideways, "page scrolls sideways by (px)").toBeLessThanOrEqual(1);
  });
});

import { expectAccessible } from "../support/accessibility.ts";
import { missionPath, openConsole } from "../support/console.ts";
import { expect, test } from "../support/fixtures.ts";
import { DEV_ONLY } from "../support/keyboard.ts";
import { ANY_STATE, waitForScreen } from "../support/screen.ts";
import { guardReadOnly } from "../support/read-only.ts";

// R50c (DEC-R50b-3): the spacecraft picker on a real screen, not only the kit's harness. Protocol
// anomalies carries it as its Spacecraft filter. Read-only: it types into the search, which is a GET.
test.beforeEach(({ page }) => guardReadOnly(page));

test.describe("Spacecraft picker on Protocol anomalies · a11y", () => {
  test("axe is clean closed and open, and the listbox is the keyboard's", async ({ page }) => {
    await openConsole(page, missionPath("telemetry/protocol"), "domcontentloaded");
    await waitForScreen(page, undefined, ANY_STATE);
    const picker = page.getByRole("combobox", { name: "Spacecraft" });
    await expect(picker).toBeVisible();
    await expectAccessible(page, { exclude: DEV_ONLY });

    await picker.focus();
    await page.keyboard.press("ArrowDown");
    await expect(picker).toHaveAttribute("aria-expanded", "true");
    await expect(page.getByRole("listbox")).toBeVisible();
    // The live region says what the list holds, and focus stays in the input.
    await expect(page.getByRole("status").filter({ hasText: /match/ })).toBeVisible();
    await expect(picker).toBeFocused();
    await expectAccessible(page, { exclude: DEV_ONLY });

    await page.keyboard.press("Escape");
    await expect(picker).toHaveAttribute("aria-expanded", "false");
    await expect(picker).toBeFocused();
  });
});

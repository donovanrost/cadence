import { describe, expect, it } from "vite-plus/test";
import { DIAGONAL_A11Y, FULL_A11Y, planRun, touchesA11y } from "./run-plan.ts";

describe("touchesA11y", () => {
  it.each([
    "frontend/apps/console/e2e/a11y/sweep.a11y.ts",
    "frontend/apps/console/e2e/support/keyboard.ts",
    "frontend/apps/console/src/shell/AppShell.vue",
    "frontend/apps/console/src/ui.ts",
    "frontend/packages/apogee-ui/src/ApButton.vue",
    "apps/console/playwright.config.ts",
  ])("%s needs the full a11y matrix", (file) => expect(touchesA11y(file)).toBe(true));

  it.each([
    "frontend/apps/console/src/features/fleet/FleetScreen.vue",
    "frontend/apps/console/e2e/settings.e2e.ts",
    "frontend/apps/console/e2e/scale/fleet-scale.perf.ts",
    "apps/cadence_web/lib/x.ex",
  ])("%s does not", (file) => expect(touchesA11y(file)).toBe(false));
});

describe("planRun", () => {
  it("a routine run with an unrelated diff runs the diagonal pair and scale at 1,000", () => {
    const plan = planRun({
      mode: "routine",
      a11y: "auto",
      changed: ["frontend/apps/console/e2e/now.e2e.ts"],
    });
    expect(plan.projects).toEqual(["desktop", "desktop-serial", ...DIAGONAL_A11Y]);
    expect(plan.scale.sizes).toBe("1000");
  });

  it("a routine run with a kit change runs all four", () => {
    const plan = planRun({
      mode: "routine",
      a11y: "auto",
      changed: ["frontend/packages/apogee-ui/src/x.ts"],
    });
    expect(plan.projects).toEqual(["desktop", "desktop-serial", ...FULL_A11Y]);
    expect(plan.a11yWhy).toContain("apogee-ui");
  });

  it("a full run runs all four and scale at 500 and 1,000", () => {
    const plan = planRun({ mode: "full", a11y: "auto", changed: [] });
    expect(plan.projects).toEqual(["desktop", "desktop-serial", ...FULL_A11Y]);
    expect(plan.scale.sizes).toBe("500,1000");
  });

  it("an unreadable diff never narrows to the pair", () => {
    expect(planRun({ mode: "routine", a11y: "auto", changed: null }).projects).toContain(
      "a11y-phone-admin",
    );
  });

  it("an explicit choice wins", () => {
    expect(planRun({ mode: "full", a11y: "diagonal", changed: [] }).projects).toHaveLength(4);
    expect(planRun({ mode: "routine", a11y: "full", changed: [] }).projects).toHaveLength(6);
  });
});

import { availableParallelism, loadavg } from "node:os";
import { defineConfig, devices } from "@playwright/test";
import { chooseWorkers } from "./e2e/support/budget.ts";
import { BASE_URL, DEFAULT_STORAGE_STATE, storageStateFor } from "./e2e/support/env.ts";
import { A11Y_PERSONAS, A11Y_VIEWPORTS } from "./e2e/support/a11y-projects.ts";

/** Specs that stage a change set on the shared server (docs/apogee/qa/e2e.md §1). */
const SERIAL_SPECS = /\/(changes|setup-stations|setup-add-spacecraft)\.e2e\.ts$/;

/** Half the cores (2 to 4), 2 when the machine is busy; E2E_WORKERS wins (DEC-T1-1). */
const { workers } = chooseWorkers(
  availableParallelism(),
  loadavg()[0] ?? 0,
  process.env["E2E_WORKERS"],
);

/**
 * Recording a trace costs about a tenth of every test's time (R154: 276 s of test time with it, 261 s without,
 * the second at the heavier load). CI keeps `retain-on-failure` (a failure there has no second chance); a local
 * run records nothing, and `E2E_TRACE=on` records again when a failure needs it.
 */
const trace = process.env["CI"] || process.env["E2E_TRACE"] === "on" ? "retain-on-failure" : "off";

// Console e2e runs against a live Phoenix server (docs/dev-environment.md).
// It is deliberately not part of the workspace `test` script.
export default defineConfig({
  testDir: "./e2e",
  outputDir: "./test-results",
  fullyParallel: true,
  workers,
  // DEC-T1-1: a hung test costs 30 s, not 60; a stack that is down ends the run after ten failures.
  timeout: 30_000,
  expect: { timeout: 5_000 },
  maxFailures: 10,
  forbidOnly: Boolean(process.env["CI"]),
  retries: 0,
  reporter: [
    ["list"],
    ["html", { open: "never", outputFolder: "./playwright-report" }],
    ["./e2e/support/budget-reporter.ts"],
  ],
  use: {
    baseURL: BASE_URL,
    trace,
    screenshot: "only-on-failure",
  },
  projects: [
    {
      name: "setup",
      testMatch: /.*\.setup\.ts/,
      // #242 (director): sign-in is never traced or recorded; the specs only reuse its storageState.
      use: { trace: "off", video: "off" },
      // The console sign-in page can take 10–20 s to connect on the loaded laptop; retry once.
      retries: 1,
    },
    {
      name: "desktop",
      testMatch: /.*\.e2e\.ts/,
      testIgnore: SERIAL_SPECS,
      dependencies: ["setup"],
      use: {
        ...devices["Desktop Chrome"],
        viewport: { width: 1512, height: 1000 },
        storageState: DEFAULT_STORAGE_STATE,
      },
    },
    // e2e.md shared-state rules: these stage a QA-E2E change set and discard it, and each skips when another
    // set is staged, so they never run side by side on one server: one worker, in the config itself.
    {
      name: "desktop-serial",
      testMatch: SERIAL_SPECS,
      fullyParallel: false,
      workers: 1,
      dependencies: ["setup"],
      use: {
        ...devices["Desktop Chrome"],
        viewport: { width: 1512, height: 1000 },
        storageState: DEFAULT_STORAGE_STATE,
      },
    },
    // #176 fleet-scale budgets (*.perf.ts): timings, so it runs alone (`pnpm test:e2e:scale`) on one
    // worker, and nothing records it: a trace's DOM snapshots and body capture would run inside the
    // measured loads. 45 s is three loads at the 10 s budget plus slack.
    {
      name: "scale",
      testMatch: /.*\.perf\.ts/,
      fullyParallel: false,
      workers: 1,
      timeout: 45_000,
      dependencies: ["setup"],
      use: {
        ...devices["Desktop Chrome"],
        viewport: { width: 1512, height: 1000 },
        storageState: DEFAULT_STORAGE_STATE,
        trace: "off",
        screenshot: "off",
        video: "off",
      },
    },
    // Crawler (docs/how-to/run-the-crawler.md): `crawl-prepare` fills the route inventory over REST, then `crawl`
    // visits every route once per persona. Run both through e2e/crawl/run.sh (`pnpm test:crawl`); neither is
    // part of the routine suite. `crawl` declares its tests from e2e/.crawl/inventory.json, so it runs with
    // --no-deps after prepare.
    {
      name: "crawl-prepare",
      testMatch: /crawl\/prepare\.crawl\.ts/,
      dependencies: ["setup"],
      use: { trace: "off", video: "off" },
    },
    {
      name: "crawl",
      testMatch: /crawl\/visit\.crawl\.ts/,
      fullyParallel: true,
      // T1: 30 s per test; the ready wait itself gives up at 20 s.
      timeout: 30_000,
      use: {
        ...devices["Desktop Chrome"],
        viewport: { width: 1512, height: 1000 },
        trace: "off",
        video: "off",
        screenshot: "only-on-failure",
      },
    },
    // #189 per-screen a11y passes (*.a11y.ts): each spec runs at 1440 and 390, as an organization
    // admin and as a member, like qa's run 2. The spec reads its persona from the project metadata.
    ...A11Y_VIEWPORTS.flatMap((size) =>
      A11Y_PERSONAS.map((persona) => ({
        name: `a11y-${size.name}-${persona.name}`,
        testMatch: /.*\.a11y\.ts/,
        dependencies: ["setup"],
        metadata: { persona: persona.name },
        use: {
          ...devices["Desktop Chrome"],
          viewport: size.viewport,
          storageState: storageStateFor(persona.key),
        },
      })),
    ),
  ],
});

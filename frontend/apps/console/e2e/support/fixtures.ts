import { test as base, expect, type Page, type Request, type Response } from "@playwright/test";
import { BUDGET_MS, judge, relativeFile } from "./budget.ts";
import { BASE_URL } from "./env.ts";
import { KNOWN_RENDERING } from "./rendering-known.ts";
import { applyKnown, formatHits, renderingSweep } from "./rendering-sweep.ts";

/** Everything the browser complained about while a test ran. */
export interface BrowserDiagnostics {
  readonly pageErrors: string[];
  readonly consoleErrors: string[];
  readonly failedRequests: string[];
}

interface DiagnosticsFixtures {
  /**
   * Diagnostics a test expects (e.g. a deliberate 404 in an error-state test), as one RegExp.
   * Build it with `allow(...)`. A single value, not an array: Playwright reads an array option
   * as a `[value, fixtureOptions]` tuple.
   */
  allowedDiagnostics: RegExp | null;
  diagnostics: BrowserDiagnostics;
  /** Fails the test when the page ends with a leaked value on screen (`renderingSweep`). */
  renderingSweep: undefined;
  /**
   * Faro is OFF in every test (an init script sets `window.__CADENCE_FARO__ = "off"`, which can only
   * turn Faro off), so no chunk loads, `fetch` is not patched and boot is not delayed even on a stack
   * that configures Faro. Only e2e/faro.e2e.ts sets `"on"`.
   */
  faro: "off" | "on";
  /** Fails the test over its time budget (`budget.ts`); it tears down last, so it counts everything. */
  budget: undefined;
}

const appOrigin = new URL(BASE_URL).origin;

function isAppRequest(request: Request): boolean {
  return new URL(request.url()).origin === appOrigin;
}

function describeFailedRequest(request: Request): string | null {
  const errorText = request.failure()?.errorText ?? "unknown";
  // Navigations and unmounting components cancel in-flight requests; that is not a defect.
  if (errorText === "net::ERR_ABORTED") return null;
  return `${request.method()} ${request.url()} failed: ${errorText}`;
}

function describeErrorResponse(response: Response): string | null {
  if (response.status() < 400 || !isAppRequest(response.request())) return null;
  return `${response.request().method()} ${response.url()} -> ${response.status()}`;
}

function collect(page: Page): BrowserDiagnostics {
  const diagnostics: BrowserDiagnostics = { pageErrors: [], consoleErrors: [], failedRequests: [] };
  page.on("pageerror", (error) => diagnostics.pageErrors.push(error.message));
  page.on("console", (message) => {
    if (message.type() !== "error") return;
    const source = message.location().url;
    diagnostics.consoleErrors.push(source ? `${message.text()} (${source})` : message.text());
  });
  page.on("requestfailed", (request) => {
    const described = describeFailedRequest(request);
    if (described !== null) diagnostics.failedRequests.push(described);
  });
  page.on("response", (response) => {
    const described = describeErrorResponse(response);
    if (described !== null) diagnostics.failedRequests.push(described);
  });
  return diagnostics;
}

function unexpected(entries: readonly string[], allowed: RegExp | null): string[] {
  return allowed === null ? [...entries] : entries.filter((entry) => !allowed.test(entry));
}

/** Combines patterns into the single RegExp `allowedDiagnostics` takes. */
export function allow(...patterns: readonly RegExp[]): RegExp {
  return new RegExp(patterns.map((pattern) => `(?:${pattern.source})`).join("|"));
}

/**
 * Every console e2e test fails if the page threw, logged a console error, or had an
 * app request fail (network error or HTTP >= 400), unless the test allows it explicitly.
 */
export const test = base.extend<DiagnosticsFixtures>({
  budget: [
    // oxlint-disable-next-line no-empty-pattern -- Playwright needs a destructuring pattern, and this fixture uses no other fixture
    async ({}, use, testInfo) => {
      // TestInfo has no start time; this fixture sets up first, so this is the test's start.
      const started = Date.now();
      await use(undefined);
      // A test that failed or was skipped has said what is wrong; its time is not judged.
      if (testInfo.status !== testInfo.expectedStatus || testInfo.status === "skipped") return;
      const ms = Date.now() - started;
      testInfo.annotations.push({ type: BUDGET_MS, description: String(ms) });
      const verdict = judge(
        {
          project: testInfo.project.name,
          file: relativeFile(testInfo.file),
          title: testInfo.title,
          tags: testInfo.tags,
        },
        ms,
      );
      expect.soft(verdict.message ?? "", "test over its time budget").toBe("");
    },
    { auto: true },
  ],
  allowedDiagnostics: [null, { option: true }],
  // E2E_FARO=on runs the whole suite with Faro on (AU2): the page reports to the stack's receiver.
  faro: [process.env["E2E_FARO"] === "on" ? "on" : "off", { option: true }],
  page: async ({ page, faro }, use) => {
    if (faro === "off") {
      await page.addInitScript(() => {
        Reflect.set(window, "__CADENCE_FARO__", "off");
      });
    }
    await use(page);
  },
  diagnostics: [
    async ({ page, allowedDiagnostics }, use) => {
      const diagnostics = collect(page);
      await use(diagnostics);
      expect
        .soft(
          {
            pageErrors: unexpected(diagnostics.pageErrors, allowedDiagnostics),
            consoleErrors: unexpected(diagnostics.consoleErrors, allowedDiagnostics),
            failedRequests: unexpected(diagnostics.failedRequests, allowedDiagnostics),
          },
          "browser diagnostics",
        )
        .toEqual({ pageErrors: [], consoleErrors: [], failedRequests: [] });
    },
    { auto: true },
  ],
  renderingSweep: [
    async ({ page }, use, testInfo) => {
      await use(undefined);
      // A failed test has already said what is wrong, and its page may be anywhere.
      if (testInfo.status !== testInfo.expectedStatus) return;
      const known = KNOWN_RENDERING.filter(
        (entry) => entry.file === testInfo.file.split("/").pop() && entry.title === testInfo.title,
      );
      const started = performance.now();
      const hits = await renderingSweep(page).catch(() => []);
      // The sweep's own cost, kept in the JSON report (the budget is 50 ms per test).
      testInfo.annotations.push({
        type: "sweep-ms",
        description: (performance.now() - started).toFixed(1),
      });
      const { unexpected, stale } = applyKnown(hits, known);
      expect
        .soft(formatHits(unexpected, page.url()), "rendering sweep: a value leaked onto the screen")
        .toEqual([]);
      expect
        .soft(
          stale.map((entry) => `${entry.finding} (${entry.pattern}) no longer reproduces`),
          "rendering sweep: remove the known finding",
        )
        .toEqual([]);
    },
    { auto: true },
  ],
});

export { expect };

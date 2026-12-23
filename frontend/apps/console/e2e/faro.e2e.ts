import { gunzipSync } from "node:zlib";
import type { Request } from "@playwright/test";
import { missionPath, openConsole } from "./support/console.ts";
import { DEMO } from "./support/env.ts";
import { expect, test } from "./support/fixtures.ts";
import { readScreenSeq, waitForScreen } from "./support/screen.ts";

// Faro smoke test (qa F2b): the one test with Faro on. Parallel-safe, stages nothing, needs neither
// Alloy nor Loki: the page is served a Faro meta tag and the receiver is a route this test answers.
test.use({ faro: "on" });

const COLLECT = "http://127.0.0.1:1/collect";
const META = JSON.stringify({
  url: COLLECT,
  app: "cadence-console",
  environment: "e2e",
  stack: "e2e",
  sampleRate: 1,
});

function bodyOf(request: Request): string {
  const buffer = request.postDataBuffer();
  if (buffer === null) return "";
  return request.headers()["content-encoding"] === "gzip"
    ? gunzipSync(buffer).toString("utf8")
    : buffer.toString("utf8");
}

test("Faro sends a screen_ready measurement, a view and a trace header, and nothing identifying", async ({
  page,
}) => {
  const bodies: string[] = [];
  const api: Request[] = [];
  page.on("request", (request) => {
    if (new URL(request.url()).pathname.startsWith("/api/v1/")) api.push(request);
  });

  // The server is usually not configured for Faro (the page global cannot turn it on), so the page
  // gets the tag the server would render. It is added before the module scripts run (they run once parsing
  // is done), so nothing about the served document changes.
  await page.addInitScript((content) => {
    const add = () => {
      // A Faro-on stack renders its own tag (the shared receiver): this test's tag replaces it.
      document.querySelectorAll('meta[name="cadence-faro"]').forEach((m) => m.remove());
      const meta = document.createElement("meta");
      meta.name = "cadence-faro";
      meta.content = content;
      document.head.append(meta);
    };
    document.addEventListener("readystatechange", add, { once: true });
  }, META);
  const cors = {
    "access-control-allow-origin": "*",
    "access-control-allow-headers": "*",
    "access-control-allow-methods": "POST, OPTIONS",
  };
  await page.route(COLLECT, async (route) => {
    const request = route.request();
    if (request.method() === "POST") bodies.push(bodyOf(request));
    return route.fulfill({ status: request.method() === "OPTIONS" ? 204 : 202, headers: cors });
  });

  const measurement = page.waitForRequest(
    (request) => request.method() === "POST" && bodyOf(request).includes("screen_ready"),
  );
  await openConsole(page, missionPath("fleet"));
  await waitForScreen(page, "ops.fleet");
  await measurement;

  // Faro is up now: the next screen's reads carry a trace header.
  const seq = await readScreenSeq(page);
  await page.getByRole("navigation", { name: "Ops" }).getByRole("link", { name: "Now" }).click();
  await waitForScreen(page, "ops.now", { after: seq });
  const traced = api.filter((request) => request.headers()["traceparent"] !== undefined);
  expect(traced.length).toBeGreaterThan(0);
  expect(traced[0]?.headers()["traceparent"]).toMatch(/^00-[0-9a-f]{32}-[0-9a-f]{16}-0[01]$/);

  const sent = bodies.join("\n");
  expect(sent).toContain("screen_ready");
  expect(sent).toContain('"view":"ops.fleet"');
  expect(sent).toContain("view_changed");
  expect(sent).not.toContain(DEMO.organizationSlug);
  expect(sent).not.toContain(DEMO.missionSlug);
});

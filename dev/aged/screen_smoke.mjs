// One data-class screen of the aged mission loaded through the console: a smoke check, not a timed
// measurement (AU1 and AU2 time). Prints the screen's `data-screen-ready-ms` (the console's own mark),
// and the slowest API request with the trace id this script sent as its `traceparent` (the server's
// OpenTelemetry spans continue it, so the id resolves in Tempo when the shared stack is up).
// usage (stack up, from the repo root):  node dev/aged/screen_smoke.mjs [route ...]   routes: timeline, contacts/history, alarms
import { createRequire } from "node:module";
import { randomBytes } from "node:crypto";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "../..");
const require = createRequire(join(root, "frontend/apps/console/package.json"));
const { chromium, request } = require("@playwright/test");

const base = process.env.BASE_URL ?? "http://127.0.0.1:11009";
const org = process.env.E2E_ORG_SLUG ?? "reflect-orbital";
const mission = process.env.E2E_MISSION_SLUG ?? "earendil";
const routes = process.argv.slice(2).length ? process.argv.slice(2) : ["timeline"];

const api = await request.newContext({ baseURL: base });
const document = await (await api.get("/console/sign-in")).text();
const csrf = /<meta[^>]+name="csrf-token"[^>]+content="([^"]+)"/.exec(document)?.[1];
const signedIn = await api.post("/api/v1/auth/sign-in", {
  headers: { "x-csrf-token": csrf ?? "", accept: "application/json" },
  data: { email: process.env.CADENCE_ADMIN_EMAIL ?? "admin@example.com", password: process.env.CADENCE_ADMIN_PASSWORD },
});
if (signedIn.status() !== 200) throw new Error(`sign-in failed: ${signedIn.status()}`);
// The environment administrator has no membership: it reads the mission in admin mode, which only
// the audited step-up turns on (#1290). Sign-in renewed the session, so take its new CSRF token.
const session = (await (await api.get("/api/v1/session", { headers: { accept: "application/json" } })).json()).data;
const steppedUp = await api.post("/api/v1/session/admin-mode", {
  headers: { "x-csrf-token": session.csrf_token, accept: "application/json" },
  data: { password: process.env.CADENCE_ADMIN_PASSWORD },
});
if (steppedUp.status() !== 200) throw new Error(`admin-mode step-up failed: ${steppedUp.status()}`);
const storageState = await api.storageState();

const browser = await chromium.launch();
let failed = false;
for (const route of routes) {
  const context = await browser.newContext({ storageState, baseURL: base });
  const page = await context.newPage();
  const calls = [];
  const traces = new Map();
  await page.route("**/api/v1/**", (r) => {
    const trace = randomBytes(16).toString("hex");
    traces.set(r.request(), trace);
    r.continue({ headers: { ...r.request().headers(), traceparent: `00-${trace}-${randomBytes(8).toString("hex")}-01` } });
  });
  page.on("requestfinished", async (request) => {
    const t = request.timing();
    const response = await request.response();
    calls.push({
      url: new URL(request.url()).pathname + new URL(request.url()).search,
      ms: Math.round(t.responseEnd),
      status: response?.status() ?? 0,
      trace: traces.get(request) ?? null,
      db: response ? (await response.allHeaders())["x-cadence-db"] ?? null : null,
    });
  });
  const problems = [];
  page.on("requestfailed", (r) => problems.push(`request failed: ${new URL(r.url()).pathname} ${r.failure()?.errorText}`));
  page.on("console", (m) => { if (m.type() === "error") problems.push(`console: ${m.text().slice(0, 300)}`); });
  const started = Date.now();
  await page.goto(`/console/${org}/${mission}/${route}`);
  const ready = await page
    .waitForFunction(() => {
      const b = document.body;
      const state = b.dataset.screenState ?? "";
      if (state === "never" || (b.dataset.screenReady !== undefined && state !== "")) {
        return { route: b.dataset.screenReady ?? "", state, ms: Number(b.dataset.screenMs ?? "0"), pending: b.dataset.screenPending ?? "" };
      }
      return null;
    }, undefined, { timeout: 60_000 })
    .then((h) => h.jsonValue())
    .catch(() => null);
  const text = process.env.SMOKE_TEXT ? (await page.locator("main").innerText()).slice(0, 1500) : undefined;
  const slowest = [...calls].sort((a, b) => b.ms - a.ms)[0];
  const failedCalls = calls.filter((c) => c.status >= 400);
  const out = { route, wallMs: Date.now() - started, ready, requests: calls.length, slowest: slowest ?? null, failedCalls, top: [...calls].sort((a, b) => b.ms - a.ms).slice(0, 5).map((c) => `${c.ms} ms ${c.status} ${c.url.replace(/missions\/[^/]+/, "missions/M")} ${c.db ?? ""} trace=${c.trace}`), problems, text };
  console.log(JSON.stringify(out, null, 2));
  if (!ready || ready.state === "never" || failedCalls.length) failed = true;
  await context.close();
}
await browser.close();
process.exit(failed ? 1 : 0);

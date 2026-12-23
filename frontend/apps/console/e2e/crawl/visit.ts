import type { Browser, BrowserContext, Page } from "@playwright/test";
import { BASE_URL } from "../support/env.ts";
import { formatHits, renderingSweep } from "../support/rendering-sweep.ts";
import { readScreenSeq, waitForScreen } from "../support/screen.ts";
import { pageGate, READ_ONLY_POSTS } from "./gate.ts";
import { runInteractions } from "./interact.ts";
import { failureOf, judgeVisit, shouldEscalate, statsOf } from "./judge.ts";
import type { CrawlKnown } from "./known-findings.ts";
import { readLoad } from "./marks.ts";
import { installProbe } from "./probe.ts";
import {
  judgeGate,
  type GateObservation,
  type InpResult,
  type LoadSummary,
  type Outcome,
  type VisitRecord,
} from "./record.ts";
import { summarise, watchHeaders, type FleetIdentity, type HeaderLog } from "./requests.ts";
import { NOT_FOUND_PATH, type Visit } from "./inventory.ts";
import type { Limits } from "./targets.ts";
import { sessionFileFor } from "./paths.ts";

/**
 * One visit (D1 section 5): a fresh context with the persona's session (a cold HTTP cache for
 * free), a cold load, then warm hops (router navigations in the booted app, entered from another
 * screen), the rendering sweep and the scripted interactions. Nothing is intercepted: read-only is
 * enforced by observation (a write on mount is a failure) so the measurement is not distorted.
 */

export type VisitConfig = Readonly<{
  coldLoads: number;
  warmLoads: number;
  /** Operator persona: one warm hop, three when the first is above 70% of its limit. */
  escalate: boolean;
  interact: boolean;
  viewport: Readonly<{ width: number; height: number }>;
  faro: "off" | "on";
  graded: boolean;
  limits: Limits;
  fleet: FleetIdentity;
  known: readonly CrawlKnown[];
}>;

const ANCHOR = "account";
const ANCHOR_PATH = "/console/account";
const ESCALATED_WARM = 3;
/**
 * A visit takes no further load that would end after this long (the test's hard limit is 30 s and
 * may not be raised): a screen already several times over its limit is judged on the loads it has,
 * and the record says `capped`. A load is expected to take as long as the slowest so far plus 1.5 s
 * (the anchor hop). Every visit that is not slow takes all its loads.
 */
export const VISIT_BUDGET_MS = 26_000;

/** Whether one more load would run past the budget. */
export function wouldOverrun(startedAt: number, loads: readonly LoadSummary[]): boolean {
  const slowest = loads.reduce((m, l) => Math.max(m, l.readyMs), 0);
  return Date.now() - startedAt + slowest + 1_500 > VISIT_BUDGET_MS;
}

/** What the browser said, across every load of the visit (deduplicated at the end). */
class Watch {
  readonly console: string[] = [];
  readonly page: string[] = [];
  readonly failed: string[] = [];
  readonly denied = new Set<string>();
  readonly wrote = new Set<string>();
  joins = 0;
  readonly headers: HeaderLog;

  constructor(page: Page) {
    this.headers = watchHeaders(page);
    const origin = new URL(BASE_URL).origin;
    page.on("pageerror", (error) => this.page.push(error.message));
    page.on("console", (message) => {
      if (message.type() !== "error") return;
      const source = message.location().url;
      this.console.push(source ? `${message.text()} (${source})` : message.text());
    });
    page.on("requestfailed", (request) => {
      const text = request.failure()?.errorText ?? "unknown";
      if (text !== "net::ERR_ABORTED")
        this.failed.push(`${request.method()} ${request.url()} failed: ${text}`);
    });
    page.on("response", (response) => {
      const url = new URL(response.url());
      if (url.origin !== origin) return;
      const label = `${response.request().method()} ${url.pathname.replace(/[0-9a-f-]{8,}/g, ":id")}`;
      if (response.status() >= 400) this.failed.push(`${label} -> ${response.status()}`);
      if (response.status() === 403 && url.pathname.startsWith("/api/v1/"))
        this.denied.add(`403 ${label}`);
    });
    page.on("request", (request) => {
      const url = new URL(request.url());
      if (
        request.method() !== "GET" &&
        url.pathname.startsWith("/api/v1/") &&
        !READ_ONLY_POSTS.test(url.pathname)
      )
        this.wrote.add(`${request.method()} ${url.pathname.replace(/[0-9a-f-]{8,}/g, ":id")}`);
    });
    page.on("websocket", (socket) =>
      socket.on("framesent", (frame) => {
        if (typeof frame.payload === "string" && frame.payload.includes('"phx_join"'))
          this.joins += 1;
      }),
    );
  }
}

async function open(browser: Browser, visit: Visit, cfg: VisitConfig): Promise<BrowserContext> {
  const session = sessionFileFor(visit.persona);
  const context = await browser.newContext({
    baseURL: BASE_URL,
    viewport: cfg.viewport,
    ...(session === null ? {} : { storageState: session }),
  });
  if (cfg.faro === "off")
    await context.addInitScript(() => {
      Reflect.set(window, "__CADENCE_FARO__", "off");
    });
  await context.addInitScript(installProbe);
  return context;
}

/** A router navigation in the booted app: what Back does, so guards and `nav-start` run (F2a). */
async function hop(page: Page, path: string): Promise<void> {
  await page.evaluate((to) => {
    history.pushState(null, "", to);
    dispatchEvent(new PopStateEvent("popstate", { state: history.state as unknown }));
  }, path);
}

type Taken = Readonly<{ load: LoadSummary; loadingText: readonly string[] }>;

/** Reads the load that just reached its ready mark. */
async function measureLoad(
  page: Page,
  watch: Watch,
  route: string,
  state: string,
  cold: boolean,
  fleet: FleetIdentity,
  joinsFrom: number,
): Promise<Taken> {
  const reading = await readLoad(page, route, cold);
  if (reading === null) throw new Error(`no screen:${route} measure after the ready mark`);
  // A refresh that failed after the ready mark leaves the screen stale: the mark's attribute has it.
  const now = await page.evaluate(() => document.body.getAttribute("data-screen-state"));
  const worst = (a: string, b: string | null) =>
    ["degraded", "stale", "nominal"].find((x) => x === a || x === b) ?? a;
  const requests = summarise(
    reading.api,
    watch.headers,
    reading.windowEnd,
    watch.joins - joinsFrom,
    reading.assets,
    fleet,
  );
  return {
    load: {
      kind: cold ? "cold" : "warm",
      readyMs: reading.readyMs,
      restMs: reading.restMs,
      bootMs: reading.bootMs,
      state: worst(state, now),
      longTaskMax: reading.longTasks.max,
      longTaskCount: reading.longTasks.count,
      tbt: reading.longTasks.tbt,
      cls: reading.cls,
      shiftSources: reading.shiftSources,
      markDriftMs: reading.markDriftMs,
      bufferFull: reading.bufferFull,
      requests,
    },
    loadingText: reading.loadingText,
  };
}

export type Measurements = {
  loads: LoadSummary[];
  loadingText: string[];
  rendering: string[];
  inp: InpResult | null;
  gate: GateObservation;
  outcome: Outcome;
  detail: string | null;
  readyRoute: string | null;
  ms: number | null;
  wallMs: number | null;
  watches: Watch[];
  capped: boolean;
};

const ALLOW = { allow: ["degraded", "stale"] } as const;

/** A fresh context, one cold load: the extra cold loads of a timing-grade or confirming run. */
async function extraCold(browser: Browser, visit: Visit, cfg: VisitConfig, into: Measurements) {
  const context = await open(browser, visit, cfg);
  try {
    const page = await context.newPage();
    const watch = new Watch(page);
    into.watches.push(watch);
    await page.goto(visit.path, { waitUntil: "commit" });
    const ready = await waitForScreen(page, visit.finalRoute, ALLOW);
    const taken = await measureLoad(page, watch, ready.route, ready.state, true, cfg.fleet, 0);
    into.loads.push(taken.load);
  } finally {
    await context.close();
  }
}

/** Cold load, warm hops, sweep and interactions in one context, then the extra cold loads. */
export async function measureVisit(
  browser: Browser,
  visit: Visit,
  cfg: VisitConfig,
): Promise<Measurements> {
  const out: Measurements = {
    loads: [],
    loadingText: [],
    rendering: [],
    inp: null,
    gate: { expected: visit.expectGated, observed: false, evidence: [] },
    outcome: "ready",
    detail: null,
    readyRoute: null,
    ms: null,
    wallMs: null,
    watches: [],
    capped: false,
  };
  const context = await open(browser, visit, cfg);
  const started = Date.now();
  try {
    const page = await context.newPage();
    const watch = new Watch(page);
    out.watches.push(watch);
    const take = (taken: Taken) => {
      out.loads.push(taken.load);
      out.loadingText.push(...taken.loadingText);
    };
    await page.goto(visit.path, { waitUntil: "commit" });
    const cold = await waitForScreen(page, visit.finalRoute, ALLOW);
    out.wallMs = Date.now() - started;
    const first = await measureLoad(page, watch, cold.route, cold.state, true, cfg.fleet, 0);
    take(first);
    out.readyRoute = cold.route;
    out.ms = cold.ms;
    const evidence = [...new Set([...watch.denied, ...(await pageGate(page))])];
    out.gate = { expected: visit.expectGated, observed: evidence.length > 0, evidence };
    out.outcome = judgeGate(out.gate);
    if (out.outcome === "unexpected-gate" || out.outcome === "missing-gate")
      out.detail = `${out.outcome}: ${visit.persona} on ${visit.route} expected ${visit.expectGated ? `a gate (${visit.gateReason ?? "?"})` : "no gate"}, saw ${evidence.join("; ") || "none"}`;

    if (visit.kind === "screen") {
      const anchor =
        visit.route === ANCHOR
          ? { name: "not-found", path: `/console/${NOT_FOUND_PATH}` }
          : { name: ANCHOR, path: ANCHOR_PATH };
      const go = async (path: string, route: string) => {
        const after = await readScreenSeq(page);
        const joins = watch.joins;
        await hop(page, path);
        const ready = await waitForScreen(page, route, { after, ...ALLOW });
        return { ready, joins };
      };
      let target = cfg.escalate ? 1 : cfg.warmLoads;
      for (let k = 0; k < target; k += 1) {
        if (wouldOverrun(started, out.loads)) {
          out.capped = true;
          break;
        }
        await go(anchor.path, anchor.name);
        const { ready, joins } = await go(visit.path, visit.finalRoute);
        const taken = await measureLoad(
          page,
          watch,
          ready.route,
          ready.state,
          false,
          cfg.fleet,
          joins,
        );
        take(taken);
        if (cfg.escalate && k === 0 && shouldEscalate(taken.load.readyMs, cfg.limits.warmReady))
          target = ESCALATED_WARM;
      }
    }
    out.rendering = formatHits(await renderingSweep(page), page.url());
    if (cfg.interact && visit.kind === "screen") out.inp = await runInteractions(page);
  } catch (error) {
    out.detail = error instanceof Error ? error.message : String(error);
    const pending = /pending: (.*)$/s.exec(out.detail);
    out.outcome = pending ? "never-ready" : /Timeout/.test(out.detail) ? "wrong-route" : "error";
    const denied = out.watches.flatMap((w) => [...w.denied]);
    out.gate = { ...out.gate, observed: denied.length > 0, evidence: [...new Set(denied)] };
  } finally {
    await context.close();
  }
  if (out.outcome === "ready" || out.outcome === "gated") {
    const wanted = visit.kind === "screen" ? cfg.coldLoads : Math.min(cfg.coldLoads, 1);
    for (let k = 1; k < wanted; k += 1) {
      if (wouldOverrun(started, out.loads)) {
        out.capped = true;
        break;
      }
      await extraCold(browser, visit, cfg, out).catch((e: unknown) => {
        out.detail = e instanceof Error ? e.message : String(e);
        out.outcome = "error";
      });
    }
  }
  return out;
}

/** The worst state any load ended in: degraded before stale before nominal. */
function stateOf(loads: readonly LoadSummary[]): string | null {
  for (const state of ["degraded", "stale", "nominal"])
    if (loads.some((l) => l.state === state)) return state;
  return null;
}

const unique = (lists: readonly (readonly string[])[]): string[] => [...new Set(lists.flat())];

/** Measurements to the visit's record: statistics, judging, the failure text (null when it passes). */
export function recordOf(
  visit: Visit,
  m: Measurements,
  cfg: VisitConfig,
): { record: VisitRecord; failure: string | null } {
  const stats = statsOf(m.loads, cfg.limits);
  const errors = {
    console: unique(m.watches.map((w) => w.console)),
    page: unique(m.watches.map((w) => w.page)),
    failedRequests: unique(m.watches.map((w) => w.failed)),
  };
  const wrote = unique(m.watches.map((w) => [...w.wrote]));
  const checks = judgeVisit({
    id: visit.id,
    persona: visit.persona,
    class: visit.class,
    outcome: m.outcome,
    state: stateOf(m.loads),
    detail: m.detail,
    gateExpected: visit.expectGated,
    wrote,
    stats,
    inp: m.inp,
    errors,
    rendering: m.rendering,
    loadingText: unique([m.loadingText]),
    loads: m.loads,
    limits: cfg.limits,
    graded: cfg.graded,
    known: cfg.known,
  });
  const record: VisitRecord = {
    id: visit.id,
    route: visit.route,
    persona: visit.persona,
    class: visit.class,
    path: visit.path,
    kind: visit.kind,
    outcome: m.outcome,
    state: m.outcome === "never-ready" ? "never" : (stateOf(m.loads) as VisitRecord["state"]),
    readyRoute: m.readyRoute,
    ms: m.ms,
    wallMs: m.wallMs,
    gate: m.gate,
    wrote,
    detail: m.detail,
    measured: {
      stats,
      inp: m.inp,
      errors,
      rendering: m.rendering,
      loadingText: unique([m.loadingText]),
      checks,
      ...(m.capped ? { capped: true } : {}),
      loads: m.loads,
    },
  };
  return { record, failure: failureOf(checks) };
}

import { percentiles } from "../support/budget.ts";
import { expectedNoise } from "./noise.ts";
import { fanoutOf } from "./requests.ts";
import type { CrawlKnown } from "./known-findings.ts";
import type { Check, InpResult, LoadSummary, Measured, Outcome, Stats } from "./record.ts";
import type { Limits } from "./targets.ts";
import type { ScreenClass } from "./classes.ts";
import type { CrawlPersona } from "./personas.ts";
import { REDIRECTS } from "./inventory.ts";

/**
 * Judging a visit (D1 section 6): the checks, the statistic, and the known-finding mechanism.
 * Pure: a visit's measurements and its limits in, checks out.
 *
 * Statistic: warm is the max of the warm loads taken (3; an operator takes 1 and escalates to 3
 * above 70% of the limit), cold the max of the cold loads taken (1 in a routine crawl, 3 for the
 * ops class in a timing-grade run, 20 in a confirmation). Graded numerics take the max over every
 * load taken. Everything else (errors, rendering, ...) fails on any occurrence.
 */

/** A visit whose first warm hop is above this share of its limit gets two more hops. */
export const ESCALATE_ABOVE = 0.7;
/** The protocol's spread line: above 25% of the median a visit is noisy (and by at least 50 ms). */
export const NOISY_PCT = 25;
const NOISY_FLOOR_MS = 50;
/** The probe's mutation observer and the console's own mark differ by more than this: `markDrift`. */
export const DRIFT_TOLERANCE_MS = 50;

/** The visits that may read the whole fleet: Fleet and Now, and the routes that end on Now (R50 design section 8). */
export const FLEET_SCREENS: ReadonlySet<string> = new Set([
  "ops.fleet",
  "ops.now",
  ...Object.entries(REDIRECTS)
    .filter(([, to]) => to === "ops.now")
    .map(([from]) => from),
]);

/**
 * Serial request depth the Spacecraft detail may reach: one. The tabs read by SCID beside the row
 * read (R94); a tab whose second read needs data of its first carries a known entry (QA-9401).
 */
export const DETAIL_SERIAL_DEPTH = 1;
const isDetail = (id: string): boolean => id.startsWith("ops.spacecraft[");

const max = (values: readonly number[]): number | null =>
  values.length === 0 ? null : Math.max(...values);
const round = (n: number): number => Math.round(n);

/** Whether the first warm hop calls for the remaining two (operator persona only, D1 6.2). */
export function shouldEscalate(firstWarmMs: number, warmLimit: number): boolean {
  return firstWarmMs > ESCALATE_ABOVE * warmLimit;
}

export function statsOf(loads: readonly LoadSummary[], limits: Limits): Stats {
  const cold = loads.filter((l) => l.kind === "cold");
  const warm = loads.filter((l) => l.kind === "warm");
  const warmMs = warm.map((l) => round(l.readyMs));
  const sorted = [...warmMs].sort((a, b) => a - b);
  const median = sorted.length === 0 ? null : (sorted[Math.floor((sorted.length - 1) / 2)] ?? null);
  const spread =
    median === null || median === 0 || sorted.length < 2
      ? null
      : ((sorted[sorted.length - 1] ?? 0) - (sorted[0] ?? 0)) / median;
  const slowestWarm = [...warm].sort((a, b) => b.readyMs - a.readyMs)[0];
  const slowest = slowestWarm ?? cold[0];
  const chainMs = slowestWarm?.requests.serverChainMs ?? null;
  let blame: Stats["blame"] = null;
  if (slowestWarm !== undefined && chainMs !== null) {
    const server = chainMs > limits.serverAllowance;
    const browser = slowestWarm.readyMs - chainMs > limits.browserAllowance;
    blame = server && browser ? "both" : server ? "server" : browser ? "browser" : "neither";
  }
  const slowestAny = [...loads].sort((a, b) => b.readyMs - a.readyMs)[0];
  const first = cold[0];
  return {
    n: { cold: cold.length, warm: warm.length },
    cold: {
      readyMs: cold.map((l) => round(l.readyMs)),
      max: max(cold.map((l) => round(l.readyMs))),
      restMs: first?.restMs == null ? null : round(first.restMs),
      bootMs: max(cold.flatMap((l) => (l.bootMs === null ? [] : [round(l.bootMs)]))),
      state: first?.state ?? null,
    },
    warm: {
      readyMs: warmMs,
      max: max(warmMs),
      median,
      p95: warmMs.length === 0 ? null : percentiles(warmMs).p95,
      spreadPct: spread === null ? null : round(spread * 100),
      restMs: warm.flatMap((l) => (l.restMs === null ? [] : [round(l.restMs)])),
      state: warm[warm.length - 1]?.state ?? null,
    },
    longTaskMax: round(max(loads.map((l) => l.longTaskMax)) ?? 0),
    longTaskCount: loads.reduce((n, l) => n + l.longTaskCount, 0),
    tbt: round(max(loads.map((l) => l.tbt)) ?? 0),
    // Graded on the cold loads only: a warm hop enters from the anchor, a screen of another shell
    // mode, and the shell reflows between the two modes (0.125 on every hop into an ops screen,
    // none on its cold load). That shift belongs to the anchor, not to the screen (DEC-D2b-1).
    cls: Math.round((max(cold.map((l) => l.cls)) ?? 0) * 1000) / 1000,
    clsSources: [...new Set(cold.flatMap((l) => l.shiftSources ?? []))].slice(0, 8),
    warmCls: Math.round((max(warm.map((l) => l.cls)) ?? 0) * 1000) / 1000,
    markDriftMs: max(loads.flatMap((l) => (l.markDriftMs === null ? [] : [round(l.markDriftMs)]))),
    requests: slowest?.requests ?? null,
    slowestLoad:
      slowestAny === undefined
        ? null
        : {
            kind: slowestAny.kind,
            readyMs: round(slowestAny.readyMs),
            chain: slowestAny.requests.chain,
            slowest: slowestAny.requests.slowest,
          },
    blame,
    noisy:
      spread !== null &&
      spread * 100 > NOISY_PCT &&
      (sorted[sorted.length - 1] ?? 0) - (sorted[0] ?? 0) > NOISY_FLOOR_MS,
  };
}

export type JudgeInput = Readonly<{
  id: string;
  persona: CrawlPersona;
  class: ScreenClass;
  outcome: Outcome;
  state: string | null;
  detail: string | null;
  gateExpected: boolean;
  wrote: readonly string[];
  stats: Stats;
  inp: InpResult | null;
  errors: Measured["errors"];
  rendering: readonly string[];
  loadingText: readonly string[];
  loads: readonly LoadSummary[];
  limits: Limits;
  /** False for the client-scaled condition: numeric breaches are informational. */
  graded: boolean;
  known: readonly CrawlKnown[];
}>;

type Numeric = { check: string; value: number | null; limit: number };
type Listed = { check: string; messages: readonly string[] };

function numerics(i: JudgeInput): Numeric[] {
  const { stats, limits } = i;
  const out: Numeric[] = [
    { check: "longTask", value: stats.longTaskMax, limit: limits.longTask },
    { check: "tbt", value: stats.tbt, limit: limits.tbt },
    { check: "cls", value: stats.cls, limit: limits.cls },
  ];
  if (stats.warm.max !== null)
    out.push({ check: "warmReady", value: stats.warm.max, limit: limits.warmReady });
  if (stats.cold.max !== null)
    out.push({ check: "coldReady", value: stats.cold.max, limit: limits.coldReady });
  if (stats.cold.bootMs !== null)
    out.push({ check: "boot", value: stats.cold.bootMs, limit: limits.boot });
  if (isDetail(i.id)) {
    // Warm hops only: a cold load also carries the shell's own boot chain (session, counts), which
    // belongs to the anchor and not to the screen (the same reason `cls` is graded cold-only).
    const depth = max(i.loads.filter((l) => l.kind === "warm").map((l) => l.requests.serialDepth));
    if (depth !== null)
      out.push({ check: "serialDepth", value: depth, limit: DETAIL_SERIAL_DEPTH });
  }
  if (i.inp?.ms != null) out.push({ check: "inp", value: round(i.inp.ms), limit: limits.inp });
  return out;
}

function listed(i: JudgeInput): Listed[] {
  const expected = (text: string): boolean => expectedNoise(i.gateExpected, i.persona, text);
  const failed = i.errors.failedRequests.filter((r) => !expected(r));
  const consoleErrors = i.errors.console.filter((m) => !expected(m));
  const fanout = i.loads.flatMap((l) => fanoutOf(l.requests));
  const outcomeMessage = i.detail ?? i.outcome;
  return [
    { check: "errors", messages: [...consoleErrors, ...i.errors.page, ...failed] },
    { check: "rendering", messages: i.rendering },
    { check: "loadingText", messages: i.loadingText },
    { check: "wrote", messages: i.wrote },
    {
      check: "degraded",
      messages: i.state === "degraded" ? ["ready, but a read failed (degraded)"] : [],
    },
    {
      check: "stale",
      messages: i.state === "stale" ? ["ready, but showing data that is out of date (stale)"] : [],
    },
    { check: "fanout", messages: [...new Set(fanout)] },
    {
      check: "fleetReads",
      messages: FLEET_SCREENS.has(i.id)
        ? []
        : [...new Set(i.loads.flatMap((l) => l.requests.fleetReads))],
    },
    {
      check: "markDrift",
      messages:
        i.stats.markDriftMs !== null && i.stats.markDriftMs > DRIFT_TOLERANCE_MS
          ? [`the ready mark and the probe differ by ${i.stats.markDriftMs} ms`]
          : [],
    },
    {
      check: "unexpectedGate",
      messages:
        i.outcome === "unexpected-gate" || i.outcome === "missing-gate" ? [outcomeMessage] : [],
    },
    { check: "neverReady", messages: i.outcome === "never-ready" ? [outcomeMessage] : [] },
    {
      check: "visit",
      messages: i.outcome === "error" || i.outcome === "wrong-route" ? [outcomeMessage] : [],
    },
  ];
}

const keyOf = (i: JudgeInput, check: string): CrawlKnown | undefined =>
  i.known.find(
    (k) => k.visit === i.id && k.persona === i.persona && k.class === i.class && k.check === check,
  );

function judgeNumeric(i: JudgeInput, n: Numeric): Check | null {
  const entry = keyOf(i, n.check);
  const over = n.value !== null && n.value > n.limit;
  const base = { check: n.check, value: n.value, limit: n.limit } as const;
  if (entry === undefined) {
    if (!over) return null;
    return i.graded
      ? {
          ...base,
          status: "over",
          message: `${String(n.check)} ${String(n.value)} > ${String(n.limit)}`,
        }
      : {
          ...base,
          status: "ok",
          message: `${String(n.check)} ${String(n.value)} > ${String(n.limit)} (informational: not graded)`,
        };
  }
  if (!over && entry.intermittent === true) return null;
  if (!over)
    return {
      ...base,
      status: "stale",
      finding: entry.finding,
      message: `${String(entry.finding)} is stale: ${String(n.check)} is ${String(n.value)}, within ${String(n.limit)}; remove the entry from e2e/crawl/known-findings.ts`,
    };
  if (entry.ceiling !== undefined && (n.value ?? 0) > entry.ceiling)
    return {
      ...base,
      status: "over-ceiling",
      finding: entry.finding,
      message: `over its ${String(entry.finding)} ceiling: ${String(n.check)} ${String(n.value)} > ${String(entry.ceiling)} (a known finding can only get better)`,
    };
  return { ...base, status: "known", finding: entry.finding };
}

function judgeListed(i: JudgeInput, l: Listed): Check | null {
  const entry = keyOf(i, l.check);
  const first = l.messages[0] ?? null;
  const base = { check: l.check, value: first, limit: null } as const;
  if (entry === undefined) {
    if (l.messages.length === 0) return null;
    return { ...base, status: "over", message: `${l.check}: ${l.messages.join(" | ")}` };
  }
  const uncovered = l.messages.filter((m) => !(entry.match?.test(m) ?? true));
  const covered = l.messages.length - uncovered.length;
  if (covered === 0 && entry.intermittent === true) return null;
  if (covered === 0)
    return {
      ...base,
      status: "stale",
      finding: entry.finding,
      message: `${entry.finding} is stale: no ${l.check} message matches it any more; remove the entry from e2e/crawl/known-findings.ts`,
    };
  if (uncovered.length > 0)
    return {
      ...base,
      value: uncovered[0] ?? null,
      status: "over",
      finding: entry.finding,
      message: `${l.check}: ${uncovered.join(" | ")} (not covered by ${entry.finding})`,
    };
  return { ...base, status: "known", finding: entry.finding };
}

/** The non-ok checks of a visit, plus known and informational ones; empty when the visit is clean. */
export function judgeVisit(input: JudgeInput): Check[] {
  const checks = [
    ...numerics(input).map((n) => judgeNumeric(input, n)),
    ...listed(input).map((l) => judgeListed(input, l)),
  ];
  return checks.filter((c): c is Check => c !== null);
}

/** The visit's failure text, or null when it passes (offenders, stale entries, ceilings). */
export function failureOf(checks: readonly Check[]): string | null {
  const bad = checks.filter(
    (c) => c.status === "over" || c.status === "stale" || c.status === "over-ceiling",
  );
  return bad.length === 0 ? null : bad.map((c) => c.message ?? c.check).join("\n");
}

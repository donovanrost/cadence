import type { CrawlPersona } from "./personas.ts";
import type { ScreenClass } from "./classes.ts";
import type { RequestSummary } from "./requests.ts";

/**
 * The crawl's output format (schema 1). D2a fills the per-visit identity, state, time and gate
 * outcome; D2b extends `VisitRecord` (cold and warm statistics, requests, long tasks, rendering,
 * trace ids, checks) and `Report.summary` without changing these fields.
 */
export const SCHEMA = 1;

/** How a visit ended. Only `ready` and `gated` (a predicted gate) are healthy. */
export type Outcome =
  | "ready"
  | "gated"
  | "never-ready"
  | "unexpected-gate"
  | "missing-gate"
  | "wrong-route"
  | "error";

export type GateObservation = Readonly<{
  /** The persona's expectation table says this visit is gated. */
  expected: boolean;
  /** The page showed a gate: a 403 on an API read, the admin step-up form, or a forbidden empty state. */
  observed: boolean;
  /** What showed it: `403 GET /missions/:id/...`, `step-up`, `forbidden-text`. */
  evidence: readonly string[];
}>;

export type VisitRecord = Readonly<{
  id: string;
  route: string;
  persona: CrawlPersona;
  class: ScreenClass;
  path: string;
  kind: "screen" | "redirect" | "public";
  outcome: Outcome;
  /** The ready mark's state; null when the screen never got ready. */
  state: "nominal" | "degraded" | "stale" | "never" | null;
  /** The route name the mark carried; for a redirect, where it ended. */
  readyRoute: string | null;
  /** The console's own ready time (`data-screen-ms`), cold load. D2a records it; D2b judges it. */
  ms: number | null;
  /** Wall time of the visit in the test process, navigation start to the ready mark. */
  wallMs: number | null;
  gate: GateObservation;
  /** Non-GET requests the screen made on its own (a screen that writes on mount is a finding). */
  wrote: readonly string[];
  /** The failure message when the outcome is not healthy. */
  detail: string | null;
  /** D2b: what was measured and how it was judged. Absent in a D2a-era report. */
  measured?: Measured;
}>;

/** One load of one visit (D2b). The first of a visit is `cold`; the rest are warm hops. */
export type LoadSummary = Readonly<{
  kind: "cold" | "warm";
  readyMs: number;
  restMs: number | null;
  bootMs: number | null;
  state: string;
  longTaskMax: number;
  longTaskCount: number;
  tbt: number;
  cls: number;
  /** Which elements shifted (selector-like name and boxes), from the layout-shift sources. */
  shiftSources?: readonly string[];
  markDriftMs: number | null;
  bufferFull: boolean;
  requests: RequestSummary;
}>;

export type InpResult = Readonly<{
  /** The worst scripted interaction (lab INP), null when none ran or none was reported. */
  ms: number | null;
  ran: readonly string[];
  skipped: readonly string[];
}>;

export type CheckStatus = "ok" | "over" | "known" | "stale" | "over-ceiling";

export type Check = Readonly<{
  check: string;
  /** The measured value (numbers) or the first message (lists); null when not measured. */
  value: number | string | null;
  limit: number | null;
  status: CheckStatus;
  /** The QA id of the known finding that covers this check, when one does. */
  finding?: string;
  /** What is wrong, ready to print (offenders, stale entries). */
  message?: string;
}>;

/** Statistics over a visit's loads (D1 6.2): warm gates on the max, cold on its own n. */
export type Stats = Readonly<{
  n: Readonly<{ cold: number; warm: number }>;
  cold: Readonly<{
    readyMs: readonly number[];
    max: number | null;
    restMs: number | null;
    bootMs: number | null;
    state: string | null;
  }>;
  warm: Readonly<{
    readyMs: readonly number[];
    max: number | null;
    median: number | null;
    p95: number | null;
    spreadPct: number | null;
    restMs: readonly number[];
    state: string | null;
  }>;
  longTaskMax: number;
  longTaskCount: number;
  tbt: number;
  /** Layout shift of the cold loads (graded). */
  cls: number;
  /** Layout shift of the warm hops: recorded, not graded (the anchor's shell change is in it). */
  warmCls: number;
  /** The elements that shifted on the cold loads (layout-shift sources). */
  clsSources?: readonly string[];
  markDriftMs: number | null;
  /** The requests of the slowest graded load (the slowest warm hop, else the cold load). */
  requests: RequestSummary | null;
  /**
   * The slowest load of any kind (cold or warm) with the chain and slowest request of that load:
   * an offender's request column reads this, so a cold load over its limit names its own request
   * (QA-MS3e02: the warm hops' request was shown for a cold load that waited on another).
   */
  slowestLoad?: Readonly<{
    kind: "cold" | "warm";
    readyMs: number;
    chain: readonly string[];
    slowest: RequestSummary["slowest"];
  }> | null;
  /** Who owns the time of the slowest warm load: the server chain, the browser, both or neither. */
  blame: "server" | "browser" | "both" | "neither" | null;
  noisy: boolean;
}>;

export type Measured = Readonly<{
  stats: Stats;
  inp: InpResult | null;
  errors: Readonly<{
    console: readonly string[];
    page: readonly string[];
    failedRequests: readonly string[];
  }>;
  rendering: readonly string[];
  loadingText: readonly string[];
  /** Per-visit judging, non-ok checks only (the ok ones are the limits themselves). */
  checks: readonly Check[];
  /** The visit stopped taking loads at the time cap (a slow screen): the statistic is over fewer loads. */
  capped?: boolean;
  /** Every load, kept in the raw per-visit files and dropped from the committed report. */
  loads?: readonly LoadSummary[];
}>;

/** What was scaled and how the crawl was taken (D2b). Names the conditions the numbers are for. */
export type Conditions = Readonly<{
  /** `reference` (500) or `stress` (1,000): which column of targets.json judged the visits. */
  condition: "reference" | "stress";
  serverSpacecraft: number | null;
  /** Null: nothing is scaled on the client side. */
  clientScaledTo: number | null;
  scaledEndpoints: readonly string[];
  history: string;
  viewport: string;
  faro: "off" | "on";
  graded: boolean;
  coldLoads: number;
  coldClasses: readonly string[] | null;
  warmLoads: number | null;
  /** The console build, from the document's script URLs (preflight). */
  console: string;
}>;

export type Report = Readonly<{
  schema: typeof SCHEMA;
  id: string;
  startedAt: string;
  wallS: number;
  workers: number;
  commit: string;
  /** D2b. `sweep` (indicative) or `timing` (1 worker, quiet-machine check). */
  mode?: "sweep" | "timing";
  conditions?: Conditions;
  environment?: Readonly<Record<string, unknown>>;
  /** `var/stack/measure.json` as the stack wrote it, or null when the stack is not in measure mode. */
  stack: Readonly<Record<string, unknown>> | null;
  counts: Readonly<{
    routes: number;
    visits: number;
    byPersona: Readonly<Record<string, number>>;
    byOutcome: Readonly<Record<string, number>>;
    byState: Readonly<Record<string, number>>;
    skipped: number;
    unfillable: number;
  }>;
  visits: readonly VisitRecord[];
}>;

const tally = (keys: readonly string[]): Record<string, number> =>
  keys.reduce<Record<string, number>>((acc, k) => ({ ...acc, [k]: (acc[k] ?? 0) + 1 }), {});

/** Summarises visit records into the report's counts (pure; unit-tested). */
export function countsOf(
  visits: readonly VisitRecord[],
  skipped: number,
  unfillable: number,
): Report["counts"] {
  return {
    routes: new Set(visits.map((v) => v.route)).size,
    visits: visits.length,
    byPersona: tally(visits.map((v) => v.persona)),
    byOutcome: tally(visits.map((v) => v.outcome)),
    byState: tally(visits.map((v) => v.state ?? "none")),
    skipped,
    unfillable,
  };
}

/** The outcome of a visit that reached a ready mark, from the gate expectation (D1 3.3). */
export function judgeGate(
  g: GateObservation,
): "ready" | "gated" | "unexpected-gate" | "missing-gate" {
  if (g.expected && g.observed) return "gated";
  if (g.expected) return "missing-gate";
  return g.observed ? "unexpected-gate" : "ready";
}

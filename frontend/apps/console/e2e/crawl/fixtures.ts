import type { Check, Conditions, Report, Stats, VisitRecord } from "./record.ts";
import type { RequestSummary } from "./requests.ts";

/** Builders for the crawl's unit tests: a visit record with measurements, and a report of visits. */
export const requestSummary = (over: Partial<RequestSummary> = {}): RequestSummary => ({
  count: 5,
  wireBytes: 50_000,
  decodedBytes: 200_000,
  serialDepth: 2,
  chain: ["GET /a", "GET /b"],
  serverChainMs: 100,
  joins: 1,
  repeated: [],
  distinctSpacecraft: 1,
  fleetReads: [],
  slowest: null,
  assetCount: 0,
  assetWireBytes: 0,
  ...over,
});

export const statsOf = (warm: number, over: Partial<Stats> = {}): Stats => ({
  n: { cold: 1, warm: 3 },
  cold: { readyMs: [warm * 2], max: warm * 2, restMs: warm, bootMs: 300, state: "nominal" },
  warm: {
    readyMs: [warm, warm, warm],
    max: warm,
    median: warm,
    p95: warm,
    spreadPct: 0,
    restMs: [warm],
    state: "nominal",
  },
  longTaskMax: 0,
  longTaskCount: 0,
  tbt: 0,
  cls: 0,
  warmCls: 0,
  markDriftMs: 1,
  requests: requestSummary(),
  blame: "neither",
  noisy: false,
  ...over,
});

export const visitRecord = (
  over: Partial<VisitRecord> & {
    warm?: number;
    checks?: readonly Check[];
    stats?: Partial<Stats>;
  } = {},
): VisitRecord => {
  const { warm = 300, checks = [], stats = {}, ...rest } = over;
  return {
    id: "ops.now",
    route: "ops.now",
    persona: "orgAdmin",
    class: "ops",
    path: "/console/a/b/now",
    kind: "screen",
    outcome: "ready",
    state: "nominal",
    readyRoute: "ops.now",
    ms: 600,
    wallMs: 700,
    gate: { expected: false, observed: false, evidence: [] },
    wrote: [],
    detail: null,
    measured: {
      stats: statsOf(warm, stats),
      inp: null,
      errors: { console: [], page: [], failedRequests: [] },
      rendering: [],
      loadingText: [],
      checks,
    },
    ...rest,
  };
};

export const conditions: Conditions = {
  condition: "reference",
  serverSpacecraft: 500,
  clientScaledTo: null,
  scaledEndpoints: [],
  history: "fresh",
  viewport: "1512x1000",
  faro: "off",
  graded: true,
  coldLoads: 1,
  coldClasses: null,
  warmLoads: null,
  console: "production build",
};

export const reportOf = (visits: readonly VisitRecord[], over: Partial<Report> = {}): Report => ({
  schema: 1,
  id: "crawl-x",
  startedAt: "2026-12-17T00:00:00Z",
  wallS: 100,
  workers: 1,
  commit: "abc",
  mode: "timing",
  conditions,
  environment: { targets: { sha256: "aa" }, quiet: { quiet: true, load1: 0.5, cpus: 8, busy: [] } },
  stack: null,
  counts: {
    routes: 1,
    visits: visits.length,
    byPersona: {},
    byOutcome: {},
    byState: {},
    skipped: 0,
    unfillable: 0,
  },
  visits,
  ...over,
});

/** The measurements of a fixture visit (they always have them). */
export const measuredOf = (v: VisitRecord): NonNullable<VisitRecord["measured"]> => {
  if (v.measured === undefined) throw new Error(`fixture visit ${v.id} has no measurements`);
  return v.measured;
};

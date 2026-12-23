import { describe, expect, it } from "vite-plus/test";
import { failureOf, judgeVisit, shouldEscalate, statsOf, type JudgeInput } from "./judge.ts";
import type { CrawlKnown } from "./known-findings.ts";
import type { LoadSummary } from "./record.ts";
import type { RequestSummary } from "./requests.ts";
import type { Limits } from "./targets.ts";

const limits: Limits = {
  warmReady: 800,
  coldReady: 2000,
  boot: 1000,
  longTask: 200,
  tbt: 200,
  inp: 200,
  cls: 0.1,
  neverReady: 15000,
  serverAllowance: 500,
  browserAllowance: 300,
};

const requests = (over: Partial<RequestSummary> = {}): RequestSummary => ({
  count: 4,
  wireBytes: 1000,
  decodedBytes: 4000,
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

const load = (
  kind: "cold" | "warm",
  readyMs: number,
  over: Partial<LoadSummary> = {},
): LoadSummary => ({
  kind,
  readyMs,
  restMs: readyMs - 10,
  bootMs: kind === "cold" ? 300 : null,
  state: "nominal",
  longTaskMax: 0,
  longTaskCount: 0,
  tbt: 0,
  cls: 0,

  markDriftMs: 1,
  bufferFull: false,
  requests: requests(),
  ...over,
});

const input = (loads: readonly LoadSummary[], over: Partial<JudgeInput> = {}): JudgeInput => ({
  id: "ops.now",
  persona: "orgAdmin",
  class: "ops",
  outcome: "ready",
  state: "nominal",
  detail: null,
  gateExpected: false,
  wrote: [],
  stats: statsOf(loads, limits),
  inp: null,
  errors: { console: [], page: [], failedRequests: [] },
  rendering: [],
  loadingText: [],
  loads,
  limits,
  graded: true,
  known: [],
  ...over,
});

const known = (over: Partial<CrawlKnown>): CrawlKnown => ({
  finding: "QA-1",
  visit: "ops.now",
  persona: "orgAdmin",
  class: "ops",
  check: "warmReady",
  ...over,
});

describe("statsOf", () => {
  it("takes the max of the warm hops and the max of the cold loads", () => {
    const stats = statsOf(
      [
        load("cold", 900),
        load("cold", 1200),
        load("warm", 300),
        load("warm", 700),
        load("warm", 500),
      ],
      limits,
    );
    expect(stats.warm.max).toBe(700);
    expect(stats.warm.median).toBe(500);
    expect(stats.cold.max).toBe(1200);
    expect(stats.n).toEqual({ cold: 2, warm: 3 });
  });

  it("flags a visit noisy only when the spread is over 25% of the median and 50 ms", () => {
    expect(statsOf([load("warm", 100), load("warm", 140), load("warm", 100)], limits).noisy).toBe(
      false,
    );
    expect(statsOf([load("warm", 300), load("warm", 500), load("warm", 300)], limits).noisy).toBe(
      true,
    );
  });

  it("blames the server, the browser, both or neither for the slowest warm hop", () => {
    const blame = (readyMs: number, serverChainMs: number | null) =>
      statsOf([load("warm", readyMs, { requests: requests({ serverChainMs }) })], limits).blame;
    expect(blame(700, 600)).toBe("server");
    expect(blame(700, 100)).toBe("browser");
    expect(blame(1300, 600)).toBe("both");
    expect(blame(200, 100)).toBe("neither");
    expect(blame(200, null)).toBeNull();
  });

  it("names the request of the slowest load, cold or warm, for the offender's request column", () => {
    const slowest = (endpoint: string, ms: number): RequestSummary["slowest"] => ({
      endpoint,
      ms,
      ttfbMs: ms,
      status: 200,
      wireBytes: 1,
      requestId: "r",
      traceId: null,
      db: null,
    });
    const stats = statsOf(
      [
        load("cold", 3000, {
          requests: requests({ chain: ["GET /s", "GET /c"], slowest: slowest("/c", 2600) }),
        }),
        load("warm", 400, { requests: requests({ slowest: slowest("/counts", 370) }) }),
      ],
      limits,
    );
    expect(stats.slowestLoad).toMatchObject({
      kind: "cold",
      readyMs: 3000,
      chain: ["GET /s", "GET /c"],
      slowest: { endpoint: "/c", ms: 2600 },
    });
    expect(stats.requests?.slowest?.endpoint).toBe("/counts");
    expect(statsOf([], limits).slowestLoad).toBeNull();
  });

  it("grades layout shift on the cold loads, not on warm hops entered from the anchor", () => {
    const stats = statsOf(
      [load("cold", 500, { cls: 0.01 }), load("warm", 100, { cls: 0.125 })],
      limits,
    );
    expect(stats.cls).toBe(0.01);
    expect(stats.warmCls).toBe(0.125);
  });
});

describe("shouldEscalate", () => {
  it("escalates above 70% of the limit and not at it", () => {
    expect(shouldEscalate(560, 800)).toBe(false);
    expect(shouldEscalate(561, 800)).toBe(true);
  });
});

describe("judgeVisit", () => {
  it("passes a clean visit with no checks to report", () => {
    expect(judgeVisit(input([load("cold", 900), load("warm", 300)]))).toEqual([]);
  });

  it("names the over-limit timings with value and limit", () => {
    const checks = judgeVisit(input([load("cold", 2500), load("warm", 900)]));
    expect(checks.map((c) => [c.check, c.value, c.limit, c.status])).toEqual([
      ["warmReady", 900, 800, "over"],
      ["coldReady", 2500, 2000, "over"],
    ]);
  });

  it("grades long task, TBT, boot and INP", () => {
    const loads = [
      load("cold", 500, { longTaskMax: 250, tbt: 300, bootMs: 1500 }),
      load("warm", 100),
    ];
    const checks = judgeVisit(input(loads, { inp: { ms: 260, ran: ["palette"], skipped: [] } }));
    expect(checks.map((c) => c.check).sort()).toEqual(["boot", "inp", "longTask", "tbt"]);
  });

  it("does not fail a number when the visit is not graded", () => {
    const checks = judgeVisit(input([load("warm", 900)], { graded: false }));
    expect(checks[0]).toMatchObject({ check: "warmReady", status: "ok" });
    expect(failureOf(checks)).toBeNull();
  });

  it("fails on errors, rendering, loading text, writes, degraded and fan-out", () => {
    const loads = [
      load("cold", 500, { requests: requests({ repeated: [{ endpoint: "/s/:id", count: 7 }] }) }),
    ];
    const checks = judgeVisit(
      input(loads, {
        state: "degraded",
        errors: { console: ["boom"], page: [], failedRequests: ["GET /api/v1/x -> 500"] },
        rendering: ["undefined in text"],
        loadingText: ["Loading fleet"],
        wrote: ["POST /api/v1/x"],
      }),
    );
    expect(checks.map((c) => c.check).sort()).toEqual([
      "degraded",
      "errors",
      "fanout",
      "loadingText",
      "rendering",
      "wrote",
    ]);
  });

  it("does not count the 403 of a predicted gate as an error", () => {
    const errors = {
      console: [],
      page: [],
      failedRequests: ["GET /api/v1/missions/:id/audit -> 403"],
    };
    expect(judgeVisit(input([load("cold", 100)], { gateExpected: true, errors }))).toEqual([]);
    expect(judgeVisit(input([load("cold", 100)], { gateExpected: false, errors }))[0]?.check).toBe(
      "errors",
    );
  });

  it("does not count an anonymous visitor's 401 or the browser's line for a predicted 403", () => {
    const errors = {
      console: [
        "Failed to load resource: the server responded with a status of 401 (Unauthorized) (http://x/api/v1/session)",
      ],
      page: [],
      failedRequests: ["GET /api/v1/session -> 401"],
    };
    expect(judgeVisit(input([load("cold", 100)], { persona: "anonymous", errors }))).toEqual([]);
    expect(judgeVisit(input([load("cold", 100)], { errors }))[0]?.check).toBe("errors");
    const denied = {
      console: ["Failed to load resource: the server responded with a status of 403 (Forbidden)"],
      page: [],
      failedRequests: [],
    };
    expect(judgeVisit(input([load("cold", 100)], { gateExpected: true, errors: denied }))).toEqual(
      [],
    );
  });

  it("names a mark drift over 50 ms and an outcome that is not ready", () => {
    const checks = judgeVisit(
      input([load("cold", 100, { markDriftMs: 80 })], {
        outcome: "never-ready",
        detail: "pending: x",
      }),
    );
    expect(checks.map((c) => c.check).sort()).toEqual(["markDrift", "neverReady"]);
  });
});

describe("known findings are strict", () => {
  it("a numeric entry covers a value up to its ceiling", () => {
    const loads = [load("warm", 900)];
    const checks = judgeVisit(input(loads, { known: [known({ ceiling: 1100 })] }));
    expect(checks[0]).toMatchObject({ check: "warmReady", status: "known", finding: "QA-1" });
    expect(failureOf(checks)).toBeNull();
  });

  it("fails above the ceiling: the finding got worse", () => {
    const checks = judgeVisit(input([load("warm", 1200)], { known: [known({ ceiling: 1100 })] }));
    expect(checks[0]?.status).toBe("over-ceiling");
    expect(failureOf(checks)).toContain("QA-1");
  });

  it("is stale when the check now passes, and the visit fails until the entry goes", () => {
    const checks = judgeVisit(input([load("warm", 300)], { known: [known({ ceiling: 1100 })] }));
    expect(checks[0]?.status).toBe("stale");
    expect(failureOf(checks)).toContain("remove the entry");
  });

  it("an intermittent entry is never stale when the race does not fire, and still caps", () => {
    const entry = known({ ceiling: 1100, intermittent: true });
    expect(judgeVisit(input([load("warm", 300)], { known: [entry] }))).toEqual([]);
    const listed = known({ check: "errors", match: /-> 500$/, intermittent: true });
    expect(judgeVisit(input([load("cold", 100)], { known: [listed] }))).toEqual([]);
    expect(judgeVisit(input([load("warm", 1200)], { known: [entry] }))[0]?.status).toBe(
      "over-ceiling",
    );
  });

  it("a list entry covers only the messages it matches; a new message is an offender", () => {
    const entry = known({ check: "errors", match: /-> 500$/ });
    const covered = { console: [], page: [], failedRequests: ["GET /api/v1/a -> 500"] };
    expect(
      judgeVisit(input([load("cold", 100)], { errors: covered, known: [entry] }))[0]?.status,
    ).toBe("known");
    const fresh = { ...covered, console: ["TypeError: x"] };
    const checks = judgeVisit(input([load("cold", 100)], { errors: fresh, known: [entry] }));
    expect(checks[0]?.status).toBe("over");
    expect(checks[0]?.message).toContain("TypeError");
  });

  it("a list entry that matches nothing is stale", () => {
    const entry = known({ check: "errors", match: /-> 500$/ });
    expect(judgeVisit(input([load("cold", 100)], { known: [entry] }))[0]?.status).toBe("stale");
  });

  it("an entry applies only to its own visit, persona, class and check", () => {
    const other = [
      known({ persona: "operator" }),
      known({ visit: "ops.fleet" }),
      known({ check: "coldReady" }),
    ];
    const checks = judgeVisit(input([load("warm", 900)], { known: other }));
    expect(checks.map((c) => c.status)).toEqual(["over"]);
  });

  describe("fleetReads (R50 section 8)", () => {
    const reads = (...fleetReads: string[]) => [
      load("cold", 100, { requests: requests({ fleetReads }) }),
    ];

    it("fails a screen other than Fleet and Now that reads the whole-fleet page or the layout", () => {
      const checks = judgeVisit(
        input(reads("/fleet?limit=50", "/fleet/layout"), { id: "ops.alarms" }),
      );
      expect(checks.map((c) => [c.check, c.status])).toEqual([["fleetReads", "over"]]);
      expect(failureOf(checks)).toContain("/fleet/layout");
    });

    it("lets Fleet, Now and the routes that end on Now read the fleet", () => {
      for (const id of ["ops.fleet", "ops.now", "home", "org.home"])
        expect(judgeVisit(input(reads("/fleet/layout"), { id }))).toEqual([]);
    });

    it("is known by an entry, strict: a clean visit with an entry is stale", () => {
      const entry = known({ visit: "ops.alarms", check: "fleetReads", match: /\/fleet\?limit=50/ });
      const dirty = judgeVisit(
        input(reads("/fleet?limit=50"), { id: "ops.alarms", known: [entry] }),
      );
      expect(dirty.map((c) => c.status)).toEqual(["known"]);
      const clean = judgeVisit(input(reads(), { id: "ops.alarms", known: [entry] }));
      expect(clean.map((c) => c.status)).toEqual(["stale"]);
    });
  });

  describe("serialDepth on the Spacecraft detail", () => {
    const depth = (n: number) => [load("warm", 100, { requests: requests({ serialDepth: n }) })];
    const tab = "ops.spacecraft[tab=telemetry]";

    it("passes at depth 1 and fails above it", () => {
      expect(judgeVisit(input(depth(1), { id: tab }))).toEqual([]);
      expect(judgeVisit(input(depth(2), { id: tab })).map((c) => c.status)).toEqual(["over"]);
    });

    it("grades warm hops only: a cold load carries the shell's boot chain", () => {
      const loads = [
        load("cold", 100, { requests: requests({ serialDepth: 3 }) }),
        load("warm", 100, { requests: requests({ serialDepth: 1 }) }),
      ];
      expect(judgeVisit(input(loads, { id: tab }))).toEqual([]);
    });

    it("does not grade other screens", () => {
      expect(judgeVisit(input(depth(4), { id: "ops.alarms" }))).toEqual([]);
    });

    it("holds a tab at its ceiling while QA-5002 is open, and goes stale at depth 1", () => {
      const entry = known({ visit: tab, check: "serialDepth", ceiling: 2 });
      expect(judgeVisit(input(depth(2), { id: tab, known: [entry] })).map((c) => c.status)).toEqual(
        ["known"],
      );
      expect(judgeVisit(input(depth(3), { id: tab, known: [entry] })).map((c) => c.status)).toEqual(
        ["over-ceiling"],
      );
      expect(judgeVisit(input(depth(1), { id: tab, known: [entry] })).map((c) => c.status)).toEqual(
        ["stale"],
      );
    });
  });
});

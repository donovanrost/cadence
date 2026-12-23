import { describe, expect, it } from "vite-plus/test";
import { countsOf, judgeGate, type VisitRecord } from "./record.ts";

const visit = (over: Partial<VisitRecord>): VisitRecord => ({
  id: "ops.now",
  route: "ops.now",
  persona: "orgAdmin",
  class: "ops",
  path: "/console/a/b/now",
  kind: "screen",
  outcome: "ready",
  state: "nominal",
  readyRoute: "ops.now",
  ms: 100,
  wallMs: 150,
  gate: { expected: false, observed: false, evidence: [] },
  wrote: [],
  detail: null,
  ...over,
});

describe("judgeGate", () => {
  it("is ready when nothing is gated and nothing is expected", () => {
    expect(judgeGate({ expected: false, observed: false, evidence: [] })).toBe("ready");
  });
  it("is gated when the table predicts the gate and the page shows it", () => {
    expect(judgeGate({ expected: true, observed: true, evidence: ["step-up"] })).toBe("gated");
  });
  it("names an unpredicted gate and a predicted gate that is missing", () => {
    expect(judgeGate({ expected: false, observed: true, evidence: ["403 GET /x"] })).toBe(
      "unexpected-gate",
    );
    expect(judgeGate({ expected: true, observed: false, evidence: [] })).toBe("missing-gate");
  });
});

describe("countsOf", () => {
  it("counts routes, visits, personas, outcomes and states", () => {
    const counts = countsOf(
      [
        visit({}),
        visit({ persona: "operator", outcome: "gated" }),
        visit({ id: "ops.fleet", route: "ops.fleet", state: "degraded" }),
      ],
      4,
      0,
    );
    expect(counts.routes).toBe(2);
    expect(counts.visits).toBe(3);
    expect(counts.byPersona).toEqual({ orgAdmin: 2, operator: 1 });
    expect(counts.byOutcome).toEqual({ ready: 2, gated: 1 });
    expect(counts.byState).toEqual({ nominal: 2, degraded: 1 });
    expect(counts.skipped).toBe(4);
  });
});

import { describe, expect, it } from "vite-plus/test";
import { compare, renderComparison } from "./compare.ts";
import { conditions, reportOf, requestSummary, visitRecord } from "./fixtures.ts";

const one = (warm: number, stats = {}) => reportOf([visitRecord({ warm, stats })]);

describe("compare", () => {
  it("flags a warm regression only past both 150 ms and 20%", () => {
    expect(compare(one(300), one(100)).regressions.map((c) => c.signal)).toContain("warm ready");
    // up 140 ms: under the absolute line
    expect(compare(one(240), one(100)).regressions).toEqual([]);
    // up 160 ms but only 8%: under the relative line
    expect(compare(one(2160), one(2000)).regressions).toEqual([]);
  });

  it("lists the mirror image as improvements", () => {
    const c = compare(one(100), one(300));
    expect(c.improvements.map((x) => x.signal)).toContain("warm ready");
    expect(c.regressions).toEqual([]);
  });

  it("flags requests (3 and 25%), serial depth (1) and wire bytes (100 kB and 25%)", () => {
    const before = one(100, {
      requests: requestSummary({ count: 8, serialDepth: 2, wireBytes: 200_000 }),
    });
    const after = one(100, {
      requests: requestSummary({ count: 12, serialDepth: 3, wireBytes: 320_000 }),
    });
    expect(
      compare(after, before)
        .regressions.map((c) => c.signal)
        .sort(),
    ).toEqual(["requests", "serial depth", "wire bytes"]);
    const small = one(100, {
      requests: requestSummary({ count: 10, serialDepth: 2, wireBytes: 250_000 }),
    });
    expect(compare(small, before).regressions).toEqual([]);
  });

  it("flags a long task up by 50 ms and above 100 ms, and new messages", () => {
    expect(
      compare(one(100, { longTaskMax: 120 }), one(100, { longTaskMax: 60 })).regressions.map(
        (c) => c.signal,
      ),
    ).toEqual(["long task"]);
    expect(
      compare(one(100, { longTaskMax: 90 }), one(100, { longTaskMax: 20 })).regressions,
    ).toEqual([]);
    const worse = visitRecord({ wrote: ["POST /api/v1/x"], warm: 100 });
    expect(compare(reportOf([worse]), one(100)).regressions[0]?.signal).toBe("new message");
  });

  it("flags an outcome that stops being ready and a newly offending visit", () => {
    const broke = reportOf([visitRecord({ outcome: "never-ready" })]);
    expect(compare(broke, one(100)).regressions.map((c) => c.signal)).toContain("outcome");
    const over = reportOf([
      visitRecord({ checks: [{ check: "tbt", value: 300, limit: 200, status: "over" }] }),
    ]);
    expect(compare(over, one(100)).regressions.map((c) => c.signal)).toContain("offender");
  });

  it("asks a noisy visit for twice its spread", () => {
    const noisy = (warm: number) =>
      one(warm, {
        noisy: true,
        warm: {
          readyMs: [warm],
          max: warm,
          median: warm,
          p95: warm,
          spreadPct: 80,
          restMs: [],
          state: "nominal",
        },
      });
    expect(compare(noisy(1300), noisy(1000)).regressions).toEqual([]);
    expect(compare(noisy(2800), noisy(1000)).regressions).not.toEqual([]);
  });

  it("refuses a different condition, a client-scaled report or another targets file unless forced", () => {
    const stress = reportOf([visitRecord()], {
      conditions: { ...conditions, condition: "stress" },
    });
    expect(compare(stress, one(100)).refused).toContain("different conditions");
    expect(compare(stress, one(100), true).refused).toBeNull();
    const scaled = reportOf([visitRecord()], {
      conditions: { ...conditions, clientScaledTo: 2000 },
    });
    expect(compare(scaled, one(100)).refused).toContain("client-scaled");
    const moved = reportOf([visitRecord()], { environment: { targets: { sha256: "bb" } } });
    expect(compare(moved, one(100)).refused).toContain("targets");
  });

  it("renders what it refused and what it found", () => {
    expect(
      renderComparison({ refused: "why", regressions: [], improvements: [] }, "old.json", false),
    ).toBe("Not compared with old.json: why.");
    expect(renderComparison(compare(one(300), one(100)), "old.json", false)).toContain(
      "1 regression(s)",
    );
  });
});

import { describe, expect, it } from "vite-plus/test";
import { confirmOne, offendersOf } from "./confirm.ts";
import { reportOf, visitRecord, measuredOf } from "./fixtures.ts";
import type { LoadSummary } from "./record.ts";
import { requestSummary } from "./fixtures.ts";

const warm = (readyMs: number): LoadSummary => ({
  kind: "warm",
  readyMs,
  restMs: readyMs,
  bootMs: null,
  state: "nominal",
  longTaskMax: 0,
  longTaskCount: 0,
  tbt: 0,
  cls: 0,

  markDriftMs: 0,
  bufferFull: false,
  requests: requestSummary(),
});

const withLoads = (values: readonly number[]) => {
  const v = visitRecord();
  return { ...v, measured: { ...measuredOf(v), loads: values.map(warm) } };
};

describe("confirmation", () => {
  it("lists the offending pairs of a report", () => {
    const report = reportOf([
      visitRecord({ id: "a" }),
      visitRecord({
        id: "b",
        checks: [{ check: "warmReady", value: 900, limit: 800, status: "over" }],
      }),
    ]);
    expect(offendersOf(report)).toEqual([
      { persona: "orgAdmin", visit: "b", checks: ["warmReady"] },
    ]);
  });

  it("confirms when the p95 of the 20 loads is over the limit (the 19th of 20)", () => {
    const over = Array.from({ length: 20 }, (_, i) => (i < 2 ? 900 : 300)); // 2 of 20 over: p95 is the 19th = 900
    expect(confirmOne(withLoads(over), "warmReady", 800)).toMatchObject({
      n: 20,
      p95: 900,
      max: 900,
      verdict: "confirmed",
    });
  });

  it("does not confirm a max-of-3 offender whose p95 fits: noise, not a finding", () => {
    const one = Array.from({ length: 20 }, (_, i) => (i === 0 ? 900 : 300)); // 1 of 20 over: p95 = 300
    expect(confirmOne(withLoads(one), "warmReady", 800)).toMatchObject({
      p95: 300,
      max: 900,
      verdict: "not-confirmed",
    });
  });
});

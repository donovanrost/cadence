import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api/index.ts";
import { intervalsReader } from "./api.ts";
import { limitsCut, trendSentence } from "./model.ts";

/** QA-13301: limit lines the server or the reader left out are said in the chart's sentence. */
const interval = (i: number) => ({
  from: new Date(i * 1000).toISOString(),
  to: new Date(i * 1000 + 500).toISOString(),
  limit_set_name: "DEFAULT",
  limit_definition_id: "def",
  limit_definition_version: 1,
  scope: { type: "mission", ref: null },
  thresholds: { red_low: 1, yellow_low: null, yellow_high: null, red_high: null },
});
const wire = (n: number, truncated: boolean) => ({
  point_id: "EPS.VBAT",
  spacecraft_id: null,
  from: "2026-11-01T00:00:00Z",
  to: "2026-11-02T00:00:00Z",
  intervals: Array.from({ length: n }, (_, i) => interval(i)),
  truncated,
});
const read = (n: number, truncated: boolean) => {
  const r = decode(intervalsReader, wire(n, truncated));
  if (!r.ok) throw new Error(String(r.error));
  return r.value;
};
const series = [{ t: 0, min: 1, mean: 2, max: 3 }];

describe("incomplete limit lines", () => {
  it("are flagged for a cut list and for a server that read only the newest generations", () => {
    expect(limitsCut(read(5, false))).toBe(false);
    expect(limitsCut(read(1_003, false))).toBe(true);
    expect(limitsCut(read(5, true))).toBe(true);
    expect(limitsCut(null)).toBe(false);
  });

  it("the sentence says some limit changes are not drawn", () => {
    expect(trendSentence("VBAT", "24 h", series, [], false)).not.toContain("not drawn");
    expect(trendSentence("VBAT", "24 h", series, [], true)).toContain(
      "Some limit changes in this window are not drawn.",
    );
  });
});

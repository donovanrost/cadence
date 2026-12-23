import { describe, expect, it } from "vite-plus/test";
import { decoders as d } from "@/api";
import { latestValuesReader } from "./api.ts";

/**
 * QA-2416 (R127): the server bounds a latest-values answer by its size (8 MB, about 50,000 values),
 * not by 5,000 values, so 10 points over 501 craft is a valid answer and must read whole.
 */
const value = (i: number) => ({
  spacecraft_id: `sc-${i}`,
  point_id: "pt-1",
  value_json: "1",
  received_at: null,
  stale: false,
});

describe("latest values", () => {
  it("reads a fleet's worth of values past 5000 whole", () => {
    const read = latestValuesReader({ values: Array.from({ length: 5_010 }, (_, i) => value(i)) });
    expect(read.values).toHaveLength(5_010);
    expect(d.omittedOf(read.values)).toBe(0);
  });
});

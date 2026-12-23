import { describe, expect, it } from "vite-plus/test";
import { decoders as d } from "@/api";
import { rawKindsReader } from "./api.ts";

/** QA-2416 (R127): the raw kinds are an open set that grows with what the mission logs. */
describe("raw kinds past their cap", () => {
  it("reads the first 500 and counts the rest", () => {
    const read = rawKindsReader({
      raw_kinds: Array.from({ length: 503 }, (_, i) => ({
        raw_kind: `kind_${i}`,
        kind: "contact",
        count: 1,
      })),
    });
    expect(read.raw_kinds).toHaveLength(500);
    expect(d.omittedOf(read.raw_kinds)).toBe(3);
  });
});

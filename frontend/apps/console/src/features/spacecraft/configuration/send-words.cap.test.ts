import { describe, expect, it } from "vite-plus/test";
import { decoders as d } from "@/api";
import { notApprovedReader } from "./send-words.ts";

/** QA-2416 (R127): the unapproved revisions a refused send names thin past their cap, never fail. */
describe("a refused send's unapproved revisions", () => {
  it("reads the first 100 and counts the rest", () => {
    const read = notApprovedReader({
      mission_model_revision_ids: Array.from({ length: 103 }, (_, i) => `m-${i}`),
      catalog_revision_numbers: Array.from({ length: 104 }, (_, i) => i),
    });
    expect(read.mission_model_revision_ids).toHaveLength(100);
    expect(d.omittedOf(read.mission_model_revision_ids)).toBe(3);
    expect(read.catalog_revision_numbers).toHaveLength(100);
    expect(d.omittedOf(read.catalog_revision_numbers)).toBe(4);
  });
});

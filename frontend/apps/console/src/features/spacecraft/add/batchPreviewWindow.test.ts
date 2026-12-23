import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import BatchPreview from "./BatchPreview.vue";
import type { ProposedSpacecraft } from "./batch.ts";

/** QA-2505 (R95): the preview of a 500-craft batch draws a window of its rows, not all 500. */
const rows = (n: number): ProposedSpacecraft[] =>
  Array.from({ length: n }, (_, i) => ({
    key: `gen-${i}`,
    name: `EARENDIL-${i + 1}`,
    scid: 100 + i,
    norad: null,
    plane: 1,
    slot: i + 1,
    profileName: null,
    problems: i % 7 === 0 ? ["SCID is taken; NORAD id is missing"] : [],
  }));

async function shownRows(n: number) {
  const w = mount(BatchPreview, { props: { rows: rows(n) } });
  await w.find("button[aria-expanded]").trigger("click");
  const count = w.findAll("tbody tr[aria-rowindex], tbody tr:not([aria-hidden])").length;
  w.unmount();
  return count;
}

describe("BatchPreview rows (QA-2505)", () => {
  it("draws every row of a small batch and a window of a 500-craft batch", async () => {
    expect(await shownRows(50)).toBe(50);
    expect(await shownRows(500)).toBeLessThanOrEqual(60);
  });
});

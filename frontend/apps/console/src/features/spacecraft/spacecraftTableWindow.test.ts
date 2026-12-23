import { mount, RouterLinkStub } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { scid, spacecraftId } from "@/api/index.ts";
import SpacecraftTable from "./SpacecraftTable.vue";
import type { SpacecraftRow } from "./api/index.ts";

/** QA-2505 (R95): the Setup directory keeps every loaded page; the DOM keeps only a window. */
const row = (i: number): SpacecraftRow => ({
  id: spacecraftId(`sc-${i}`),
  name: `EARENDIL-${i}`,
  scid: scid(i),
  noradId: null,
  plane: 1,
  slot: i,
  profile: null,
  routingRuleCount: 2,
  ready: true,
  lastReceivedAt: null,
  approvalWithdrawn: null,
});

const drawn = (n: number) => {
  const w = mount(SpacecraftTable, {
    props: { rows: Array.from({ length: n }, (_, i) => row(i + 1)) },
    global: { stubs: { RouterLink: RouterLinkStub } },
  });
  const count = w.findAll("tbody tr:not([aria-hidden])").length;
  w.unmount();
  return count;
};

describe("SpacecraftTable rows (QA-2505)", () => {
  it("draws all of 50 and a window of 500", () => {
    expect(drawn(50)).toBe(50);
    expect(drawn(500)).toBeLessThanOrEqual(60);
  });
});

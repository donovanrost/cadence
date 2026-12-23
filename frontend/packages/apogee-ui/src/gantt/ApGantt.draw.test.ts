import { mount } from "@vue/test-utils";
import { describe, expect, it, vi } from "vite-plus/test";
import ApGantt from "../ApGantt.vue";
import * as model from "./model.ts";
import type { GanttBar } from "./model.ts";

vi.mock("./model.ts", async (original) => {
  const actual = await original<typeof import("./model.ts")>();
  return { ...actual, extent: vi.fn(actual.extent) };
});

const H = 3_600_000;
const window = { from: 0, to: 6 * H };

function fixture(rowCount: number, perRow: number) {
  const rows = Array.from({ length: rowCount }, (_, i) => ({ id: `r${i}`, label: `R${i}` }));
  const bars: GanttBar[] = rows.flatMap((row, r) =>
    Array.from({ length: perRow }, (_, i) => ({
      id: `${row.id}-${i}`,
      rowId: row.id,
      from: (i * 6 * H) / perRow,
      to: (i * 6 * H) / perRow + 600_000,
      kind: "scheduled" as const,
      label: String(r),
      description: `${row.id} pass ${i}`,
    })),
  );
  return { rows, bars };
}

describe("ApGantt draw cost (QA-2507, QA-2407)", () => {
  it("places each bar once per change of the bars, not per render, and not for the clock", async () => {
    const { rows, bars } = fixture(20, 10);
    const extent = vi.mocked(model.extent);
    extent.mockClear();
    const wrapper = mount(ApGantt, {
      props: { label: "Passes", rows, bars, window, now: H, selected: null },
    });
    expect(extent).toHaveBeenCalledTimes(bars.length);
    extent.mockClear();
    // The now line moving, and a selection, redraw nothing that is derived from the bars.
    await wrapper.setProps({ now: H + 10_000 });
    await wrapper.setProps({ selected: "r1-1" });
    expect(extent).toHaveBeenCalledTimes(0);
    // New bars are placed once each.
    await wrapper.setProps({ bars: bars.slice(0, 100) });
    expect(extent).toHaveBeenCalledTimes(100);
    wrapper.unmount();
  });

  it("draws and re-draws 1,000 bars quickly (client CPU on fixed data, a loaded laptop)", async () => {
    const { rows, bars } = fixture(50, 20);
    const wrapper = mount(ApGantt, {
      props: { label: "Passes", rows, bars, window, now: H, selected: null },
    });
    const start = performance.now();
    await wrapper.setProps({ bars: bars.map((b) => ({ ...b })) });
    const redraw = performance.now() - start;
    const key = performance.now();
    model.neighbour(rows, bars, "r10-5", "ArrowDown", model.sortedByRow(bars));
    const arrow = performance.now() - key;
    expect(redraw).toBeLessThan(500);
    expect(arrow).toBeLessThan(20);
    wrapper.unmount();
  });
});

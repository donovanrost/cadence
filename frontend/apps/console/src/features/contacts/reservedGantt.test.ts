import { describe, expect, it } from "vite-plus/test";
import { reservedGanttHeight } from "./gantt.ts";

describe("the pass schedule reserves its height before its passes arrive", () => {
  it("holds the legend, the axis and one lane per station", () => {
    expect(reservedGanttHeight(3)).toBe(64 + 3 * 31);
  });
  it("holds one lane while the stations are not yet known", () => {
    expect(reservedGanttHeight(null)).toBe(reservedGanttHeight(1));
    expect(reservedGanttHeight(0)).toBe(reservedGanttHeight(1));
  });
  it("stops growing for a long roster, which scrolls in its pane", () => {
    expect(reservedGanttHeight(500)).toBe(reservedGanttHeight(8));
  });
});

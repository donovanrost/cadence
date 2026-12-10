import type uPlot from "uplot";
import { describe, expect, it } from "vite-plus/test";
import { draggedRange, utcTimeLabels } from "./chart-plot.ts";

const u = {} as uPlot;
const at = (iso: string) => Date.parse(iso) / 1000;

describe("x axis labels (UTC, §4)", () => {
  it("labels minutes in 24-hour UTC, not local 12-hour", () => {
    expect(
      utcTimeLabels(u, [at("2026-11-14T07:00:00Z"), at("2026-11-14T07:15:00Z")], 0, 50, 300),
    ).toEqual(["07:00", "07:15"]);
  });
  it("adds seconds below a minute's spacing and shows the date at a day's", () => {
    expect(utcTimeLabels(u, [at("2026-11-14T07:20:02Z")], 0, 50, 10)).toEqual(["07:20:02"]);
    expect(utcTimeLabels(u, [at("2026-11-13T00:00:00Z")], 0, 50, 86_400)).toEqual(["11-13"]);
  });
});

describe("a dragged span (set the dashboard's range)", () => {
  /** A plot dragged over px 100..(100 + width); one pixel is one second. */
  const chart = (width: number) => ({
    select: { left: 100, width },
    posToVal: (px: number) => 1_800_000_000 + px,
  });
  it("is the span as UTC instants", () => {
    expect(draggedRange(chart(200))).toEqual({
      from: "2027-01-15T08:01:40.000Z",
      to: "2027-01-15T08:05:00.000Z",
    });
  });
  it("is nothing for a drag narrower than a click", () => {
    expect(draggedRange(chart(3))).toBeNull();
  });
});

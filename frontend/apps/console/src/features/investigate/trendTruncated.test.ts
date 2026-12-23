import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api/index.ts";
import { historyReader } from "./api.ts";
import { bucketedLine, bucketWidthWords, seriesLegend, toSeries, truncatedLine } from "./model.ts";
import TrendBlock from "./TrendBlock.vue";

type Shape = { truncated?: boolean; resolution?: "raw" | "bucketed"; width?: number };

const read = (from: string, to: string, firstAt: string | null, shape: Shape = {}) => {
  const r = decode(historyReader, {
    point_id: "EPS.VBAT",
    unit: "V",
    description: null,
    spacecraft_id: "sc-312",
    from,
    to,
    bucket_width_ms: shape.width ?? 60_000,
    truncated: shape.truncated ?? false,
    resolution: shape.resolution ?? "raw",
    buckets: firstAt
      ? [{ t: firstAt, t_end: to, min: 1, max: 9, last: 8, mean: 4, count: 6_000 }]
      : [],
  });
  if (!r.ok) throw new Error(r.error.message);
  return r.value;
};

describe("a read the server cut says how much it shows (D11, ux)", () => {
  it("names the newest samples it kept: the first bucket to the window's end", () => {
    expect(
      truncatedLine(
        read("2026-11-16T09:00:00Z", "2026-11-16T15:00:00Z", "2026-11-16T10:12:00Z", {
          truncated: true,
        }),
      ),
    ).toBe(
      "This range has more samples than one read returns (10,000). The plot shows the newest samples, 10:12Z to 15:00Z; older samples weren't read. Pick a shorter or later range to see them.",
    );
  });

  it("dates both ends when the shown span crosses days (§4)", () => {
    expect(
      truncatedLine(
        read("2026-11-15T22:00:00Z", "2026-11-16T22:00:00Z", "2026-11-15T23:12:00Z", {
          truncated: true,
        }),
      ),
    ).toContain("samples, 11-15 23:12Z to 11-16 22:00Z; older samples weren't read.");
  });

  it("says nothing when the read wasn't cut", () => {
    expect(truncatedLine(read("2026-11-16T09:00:00Z", "2026-11-16T15:00:00Z", null))).toBe(null);
  });
});

describe("ruling 4: a window over the read cap is bucketed, and the plot says so", () => {
  const bucketed = read("2026-11-16T09:00:00Z", "2026-11-16T15:00:00Z", "2026-11-16T09:00:00Z", {
    resolution: "bucketed",
    width: 30_000,
  });

  it("words the bucket width", () => {
    expect([30_000, 120_000, 5_400_000, 7_200_000].map(bucketWidthWords)).toEqual([
      "30 s",
      "2 min",
      "1 h 30 min",
      "2 h",
    ]);
  });

  it("says 1 point per bucket width, and only for a bucketed read", () => {
    expect(bucketedLine(bucketed)).toBe(
      "Bucketed: 1 point per 30 s. This range holds more than 10,000 samples, so the plot shows the last value and the min–max range of each 30 s.",
    );
    expect(bucketedLine(read("2026-11-16T09:00:00Z", "2026-11-16T15:00:00Z", null))).toBe(null);
  });

  it("draws the last value as the line of a bucketed read, the mean of a raw one", () => {
    expect(toSeries(bucketed)[0]).toMatchObject({ min: 1, mean: 8, max: 9 });
    const raw = read("2026-11-16T09:00:00Z", "2026-11-16T15:00:00Z", "2026-11-16T09:00:00Z");
    expect(toSeries(raw)[0]).toMatchObject({ min: 1, mean: 4, max: 9 });
    expect(seriesLegend("bucketed")).toBe("last per bucket with min–max band");
    expect(seriesLegend("raw")).toBe("mean with min–max band");
  });

  it("rejects a last outside the bucket's min to max", () => {
    const r = decode(historyReader, {
      point_id: "EPS.VBAT",
      unit: "V",
      description: null,
      spacecraft_id: "sc-312",
      from: "2026-11-16T09:00:00Z",
      to: "2026-11-16T15:00:00Z",
      bucket_width_ms: 60_000,
      truncated: false,
      resolution: "bucketed",
      buckets: [
        {
          t: "2026-11-16T09:00:00Z",
          t_end: "2026-11-16T09:01:00Z",
          min: 1,
          max: 3,
          last: 5,
          mean: 2,
          count: 1,
        },
      ],
    });
    expect(r.ok).toBe(false);
  });

  const mountBlock = (value: ReturnType<typeof read>) =>
    mount(TrendBlock, {
      props: {
        pointName: "Battery",
        unit: "V",
        rangeLabel: "6 h",
        history: { status: "ready", value, receivedAt: new Date() },
        view: { window: { from: 0, to: 1 }, series: [], limits: [], sentence: "", stepMs: 60_000 },
      },
    });

  it("shows the bucketed line and the legend under the plot", () => {
    const w = mountBlock(bucketed);
    expect(w.text()).toContain("Bucketed: 1 point per 30 s.");
    expect(w.text()).toContain("last per bucket with min–max band");
  });

  it("shows the cut line under the plot", () => {
    const w = mountBlock(
      read("2026-11-16T09:00:00Z", "2026-11-16T15:00:00Z", "2026-11-16T10:12:00Z", {
        truncated: true,
      }),
    );
    expect(w.text()).toContain("older samples weren't read");
    expect(w.text()).not.toContain("Bucketed:");
  });
});

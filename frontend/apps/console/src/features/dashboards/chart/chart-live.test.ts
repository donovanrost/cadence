import { describe, expect, it } from "vite-plus/test";
import { ChartLive } from "./chart-live.ts";

/** The slice of the surface the live edge reads: a live chart of the given link state. */
function edge(input: { time_mode: string; stale?: boolean }) {
  const el = document.createElement("div");
  const surface = {
    el,
    model: { input, liveMode: () => input.time_mode === "live" },
    chart: { bbox: { left: 0, top: 0, width: 300, height: 120 } },
  };
  const live = new ChartLive(surface);
  live.renderLiveEdge();
  return live.liveEdge;
}
const label = (e: HTMLElement) => e.querySelector(".telemetry-chart-live-edge-label")?.textContent;

describe("the live edge of an empty live chart", () => {
  it("says LIVE once the snapshot is in and the socket is live, never SYNC", () => {
    const e = edge({ time_mode: "live" });
    expect(label(e)).toBe("LIVE");
    expect(e.dataset.liveStreamState).toBe("following");
  });
  it("says STALE when the socket isn't live", () => {
    const e = edge({ time_mode: "live", stale: true });
    expect(label(e)).toBe("STALE");
    expect(e.dataset.liveStreamState).toBe("stale");
  });
  it("is hidden when the chart isn't live", () => {
    expect(edge({ time_mode: "range" }).hidden).toBe(true);
  });
});

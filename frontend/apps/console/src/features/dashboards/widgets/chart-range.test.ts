import { mount } from "@vue/test-utils";
import { defineComponent, h } from "vue";
import { describe, expect, it, vi } from "vite-plus/test";
import { decode } from "@/api";
import { snapshotJson } from "../fixtures.test-support.ts";
import { PICK_CHART_RANGE } from "../model/chart-range.ts";
import { workspaceSnapshot } from "../model/snapshot.ts";
import type { ChartRange } from "../chart/chart-props.ts";
import TimeSeriesWidget from "./TimeSeriesWidget.vue";

/** Stands in for the chart: shows whether it offers the drag, and "drags" on click. */
const range: ChartRange = { from: "2026-11-14T08:00:00.000Z", to: "2026-11-14T09:00:00.000Z" };
const Chart = defineComponent({
  props: { selectable: { type: Boolean, default: false } },
  emits: { range: (_range: ChartRange) => true },
  setup:
    (props, { emit }) =>
    () =>
      h("button", {
        "data-selectable": String(props.selectable),
        onClick: () => emit("range", range),
      }),
});

function widget(provide: Record<symbol, unknown>) {
  const r = decode(workspaceSnapshot, snapshotJson("time_series"));
  const placement = r.ok ? r.value.placements[0] : undefined;
  if (!r.ok || placement?.status !== "ready") throw new Error("fixture");
  return mount(TimeSeriesWidget, {
    props: { placement, context: r.value.context, group: "g", chartId: "c", now: 0 },
    global: { stubs: { TelemetryChart: Chart }, provide },
  });
}

describe("a span dragged on a chart", () => {
  it("goes to the viewer that owns the range, and the chart offers the drag", async () => {
    const pick = vi.fn();
    const w = widget({ [PICK_CHART_RANGE as symbol]: pick });
    expect(w.get("button").attributes("data-selectable")).toBe("true");
    await w.get("button").trigger("click");
    expect(pick).toHaveBeenCalledWith(range);
  });
  it("offers no drag where nothing owns a range (present, shared)", () => {
    expect(widget({}).get("button").attributes("data-selectable")).toBe("false");
  });
});

import type { InjectionKey } from "vue";
import type { ChartRange } from "../chart/chart-props.ts";

/**
 * How a chart hands the viewer a span the operator dragged on its plot. Only the dashboard
 * viewer provides it (it owns the time range in its URL); present and shared views don't, and
 * their charts then offer no drag.
 */
export const PICK_CHART_RANGE: InjectionKey<(range: ChartRange) => void> = Symbol(
  "dashboards.pick-chart-range",
);

import type { ChartRange, TelemetryChartProps } from "./chart-props.ts";
import { ChartModel } from "./chart-model.ts";
import { ChartSurface } from "./chart-surface.ts";
import { ChartPlot } from "./chart-plot.ts";
import { ChartLegend } from "./chart-legend.ts";
import { ChartAnnotations } from "./chart-annotations.ts";
import { ChartEvents } from "./chart-events.ts";
import { ChartLimits } from "./chart-limits.ts";
import { ChartLive } from "./chart-live.ts";
import { keepingFocus } from "./chart-focus.ts";

/** Owns the mounted lifetime. Data and renderers never install global observers themselves. */
export class TelemetryChartController {
  private get model() {
    return this.surface.model;
  }
  private snapshotSignature: string;
  private readonly surface: ChartSurface;
  private readonly plot: ChartPlot;
  private readonly legend: ChartLegend;
  private readonly annotations: ChartAnnotations;
  private readonly events: ChartEvents;
  private readonly limits: ChartLimits;
  private readonly live: ChartLive;
  private readonly resizeObserver: ResizeObserver;
  private readonly themeObserver: MutationObserver;
  private disposed = false;
  constructor(
    el: HTMLElement,
    input: TelemetryChartProps,
    onRange: ((range: ChartRange) => void) | null,
  ) {
    this.snapshotSignature = snapshotSignature(input);
    this.surface = new ChartSurface(el, new ChartModel({ ...input }), () => this.rebuild());
    this.legend = new ChartLegend(this.surface);
    this.annotations = new ChartAnnotations(this.surface);
    this.events = new ChartEvents(this.surface);
    this.limits = new ChartLimits(this.surface);
    this.live = new ChartLive(this.surface);
    this.plot = new ChartPlot(
      this.surface,
      (plot) => {
        if (this.surface.plot) this.legend.renderSharedTooltip(plot);
      },
      onRange,
    );
    el.style.position = "relative";
    this.plot.mount();
    this.attachLayers();
    this.render();
    this.resizeObserver = new ResizeObserver(() => {
      if (this.disposed) return;
      this.legend.renderLegend();
      this.surface.chart.setSize(this.surface.chartSize());
      this.render();
    });
    this.resizeObserver.observe(el);
    this.themeObserver = new MutationObserver(() => {
      if (this.disposed) return;
      this.surface.themeStyles = getComputedStyle(el);
      this.rebuild();
    });
    this.themeObserver.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ["data-theme", "data-skin", "style", "class"],
    });
  }
  updateSnapshot(input: TelemetryChartProps) {
    if (this.disposed) return;
    const signature = snapshotSignature(input);
    // Equal server projections must not discard the chart's own state.
    if (signature === this.snapshotSignature) return;
    const previous = this.model;
    const next = new ChartModel({ ...input });
    if (chartIdentity(previous.input) === chartIdentity(input)) {
      next.hiddenSeriesIds = new Set(
        next.seriesList
          .filter((series) => previous.hiddenSeriesIds.has(series.id))
          .map((series) => series.id),
      );
      if (previous.input.axis_mode === input.axis_mode) next.axisMode = previous.axisMode;
    }
    const rebuild = plotSignature(previous) !== plotSignature(next);
    this.snapshotSignature = signature;
    this.surface.model = next;
    this.live.reset();
    if (rebuild) this.rebuild();
    else {
      this.surface.chart.setData(next.plotData());
      this.render();
    }
  }
  private attachLayers() {
    this.surface.el.prepend(this.events.fillLayer);
    this.surface.el.append(
      this.events.eventLayer,
      this.annotations.annotationLayer,
      this.limits.markerLayer,
      this.live.liveEdge,
      this.legend.legendLayer,
      this.legend.tooltipLayer,
    );
  }
  private render() {
    keepingFocus(this.surface.el, () => this.paint());
  }
  private paint() {
    const { el, model } = this.surface;
    el.dataset.compareSeriesCount = `${model.seriesList.filter((series) => series.role === "compare").length}`;
    el.dataset.chartPointCount = `${model.pointCount}`;
    el.dataset.chartLatestTimestampMs =
      model.latestTimestampMs === null ? "" : `${model.latestTimestampMs}`;
    if (model.liveWindowEnd !== null) {
      el.dataset.liveWindowStartMs = `${Math.round((model.liveWindowEnd - model.windowSeconds) * 1000)}`;
      el.dataset.liveWindowEndMs = `${Math.round(model.liveWindowEnd * 1000)}`;
    } else {
      delete el.dataset.liveWindowStartMs;
      delete el.dataset.liveWindowEndMs;
    }
    this.events.renderEventMarkers();
    this.annotations.renderAnnotations();
    this.limits.renderLimitMarkers();
    this.legend.renderLegend();
    this.live.renderLiveEdge();
  }
  private rebuild() {
    if (this.disposed) return;
    keepingFocus(this.surface.el, () => {
      this.plot.destroy();
      this.plot.mount();
      this.attachLayers();
      this.paint();
    });
  }
  destroyed() {
    if (this.disposed) return;
    this.disposed = true;
    this.resizeObserver.disconnect();
    this.themeObserver.disconnect();
    this.live.destroy();
    this.plot.destroy();
    for (const layer of [
      this.events.fillLayer,
      this.events.eventLayer,
      this.annotations.annotationLayer,
      this.limits.markerLayer,
      this.legend.legendLayer,
      this.legend.tooltipLayer,
    ])
      layer.remove();
  }
}

function snapshotSignature(input: TelemetryChartProps) {
  return JSON.stringify(input);
}

function chartIdentity(input: Readonly<TelemetryChartProps>) {
  return JSON.stringify([
    input.widget_id,
    input.placement_id,
    input.data_realm,
    input.data_view,
    input.time_axis,
    input.replay_run_id,
    input.data_source_id,
    input.source_binding_id,
  ]);
}

function plotSignature(model: ChartModel) {
  const options = { ...model.input };
  delete options.backfill;
  delete options.compare_backfill;
  delete options.limit_markers;
  delete options.event_markers;
  delete options.annotations;
  // The range only sets the x scale, which setData recomputes; a rolling range mustn't rebuild.
  delete options.time_from;
  delete options.time_to;
  return JSON.stringify({
    options,
    axisMode: model.axisMode,
    hidden: [...model.hiddenSeriesIds],
    // An empty range draws a different frame (blank y labels, the stale hatch): rebuild on change.
    empty: model.xs.length === 0,
    series: model.seriesList.map(({ id, label, unit, role, compare_of }) => ({
      id,
      label,
      unit,
      role,
      compare_of,
    })),
    plots: model.plotSeries.map(({ kind, seriesIndex }) => ({ kind, seriesIndex })),
  });
}

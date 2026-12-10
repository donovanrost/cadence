/** What the live edge reads of the chart's surface (the real one satisfies it). */
export interface LiveSurface {
  el: HTMLElement;
  model: { input: { stale?: boolean | undefined }; liveMode(): boolean };
  chart: { bbox: { left: number; top: number; width: number; height: number } };
}

/** `following`: the snapshot is in and the socket is live. `stale`: the socket isn't, so the data may be old. */
export type LiveStreamState = "following" | "stale";

/** Owns the live edge (the now-line) of an empty live range and its status word. */
export class ChartLive {
  readonly liveEdge: HTMLDivElement;
  private liveEdgeLabel: HTMLSpanElement | null = null;
  constructor(private readonly surface: LiveSurface) {
    this.liveEdge = this.buildLiveEdge();
  }
  destroy() {
    this.liveEdge.remove();
  }
  buildLiveEdge() {
    const edge = document.createElement("div");
    edge.className = "telemetry-chart-live-edge";
    edge.dataset.liveStreamEdge = "";
    edge.setAttribute("role", "status");

    const wash = document.createElement("span");
    wash.className = "telemetry-chart-live-edge-wash";
    edge.appendChild(wash);

    const line = document.createElement("span");
    line.className = "telemetry-chart-live-edge-line";
    edge.appendChild(line);

    const beacon = document.createElement("span");
    beacon.className = "telemetry-chart-live-edge-beacon";
    edge.appendChild(beacon);

    const label = document.createElement("span");
    label.className = "telemetry-chart-live-edge-label";
    edge.appendChild(label);

    this.liveEdgeLabel = label;
    return edge;
  }

  /**
   * The chart exists because a snapshot arrived, so the only thing that can still make the edge
   * untrustworthy is the console's socket (`stale`, set by the host from `useConnection()`).
   */
  liveStreamState(): LiveStreamState {
    return this.surface.model.input.stale ? "stale" : "following";
  }

  renderLiveEdge() {
    if (!this.surface.model.liveMode()) {
      this.liveEdge.hidden = true;
      delete this.surface.el.dataset.liveStreamState;
      return;
    }

    const bbox = this.surface.chart.bbox;

    const state = this.liveStreamState();
    const plotRight = (bbox.left || 0) + (bbox.width || this.surface.el.clientWidth);
    const edgeWidth = 64;

    this.liveEdge.hidden = false;
    this.liveEdge.dataset.liveStreamState = state;
    this.surface.el.dataset.liveStreamState = state;
    Object.assign(this.liveEdge.style, {
      left: `${Math.max(0, plotRight - edgeWidth)}px`,
      top: `${bbox.top || 0}px`,
      width: `${edgeWidth}px`,
      height: `${bbox.height || this.surface.el.clientHeight}px`,
    });

    const stale = state === "stale";
    const description = stale
      ? "Live link lost: this chart may be out of date"
      : "Live telemetry window is current";
    if (this.liveEdgeLabel) this.liveEdgeLabel.textContent = stale ? "STALE" : "LIVE";
    this.liveEdge.title = description;
    this.liveEdge.setAttribute("aria-label", description);
  }
}

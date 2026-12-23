import type { Faro } from "@grafana/faro-web-sdk";
import type { ErrorReport, RemoteFailure, ScreenResult, Sink } from "../sink.ts";
import { screenClass } from "../screen/classes.ts";

/**
 * The Faro end of the console's sink (F2a's `setSink`). Screen-ready becomes a `screen_ready`
 * measurement: integers only so Loki's `unwrap` is clean, and only closed vocabularies in the
 * context (route name, class, state), never an id or a name. In Alloy a measurement is a log line
 * in Loki, so F3 reads it with LogQL.
 */

function screenMeasurement(faro: Faro, result: ScreenResult) {
  const context = {
    view: result.route,
    cold: String(result.cold),
    state: result.state,
    class: screenClass(result.route),
  };
  if (result.state === "never" || result.readyMs === null) {
    faro.api.pushMeasurement(
      { type: "screen_never_ready", values: { pending: result.pending.length } },
      { context: { ...context, pending: result.pending.join(",") } },
    );
    return;
  }
  // keyed-by-text: measurement field names sent to Faro, not a vocabulary word map
  const values: Record<string, number> = {
    ready_ms: Math.round(result.readyMs),
    remotes: result.remotes,
    frames: result.frames,
  };
  if (result.restMs !== null) values["rest_ms"] = Math.round(result.restMs);
  if (result.bootMs !== null) values["boot_ms"] = Math.round(result.bootMs);
  faro.api.pushMeasurement({ type: "screen_ready", values }, { context });
}

export function remoteFailed(api: Pick<Faro["api"], "pushEvent">, failure: RemoteFailure) {
  api.pushEvent("remote_failed", {
    label: failure.label,
    kind: failure.kind,
    status: String(failure.status),
  });
}

/** Errors arrive through errors.ts (Vue handler, rejections, window error), never through Faro's own instrumentation. */
function error(faro: Faro, report: ErrorReport) {
  faro.api.pushError(report.error, {
    type: report.error.name,
    context: { source: report.source, route: report.route ?? "unknown" },
  });
}

export function faroSink(faro: Faro): Sink {
  return {
    screen: (result) => screenMeasurement(faro, result),
    remoteFailed: (failure) => remoteFailed(faro.api, failure),
    error: (report) => error(faro, report),
  };
}

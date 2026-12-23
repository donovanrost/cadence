/**
 * The one outlet from the browser's own measurements to whoever collects them (Faro, F2b). With no
 * sink registered the last few results are kept and replayed when one registers, so a screen that
 * became ready before the collector loaded is not lost. Nothing here leaves the browser.
 */

export type ScreenOutcome = "nominal" | "degraded" | "stale" | "never";

export type ScreenResult = Readonly<{
  /** The route name (`ops.fleet`): never a path or an id. */
  route: string;
  seq: number;
  /** Ready time in ms from the navigation start (warm) or the page's time origin (cold); null when never ready. */
  readyMs: number | null;
  /** The same without waiting for first live frames; null until reached. */
  restMs: number | null;
  /** Time origin to shell ready, on a cold load only. */
  bootMs: number | null;
  remotes: number;
  frames: number;
  state: ScreenOutcome;
  cold: boolean;
  lastRemote: string | null;
  /** Components or channels still waited for (state `never`). */
  pending: readonly string[];
}>;

export type RemoteFailure = Readonly<{ label: string; kind: string; status: number }>;

export type ErrorReport = Readonly<{
  error: Error;
  source: "vue" | "unhandledrejection" | "window";
  route: string | null;
}>;

export type Sink = Readonly<{
  screen: (result: ScreenResult) => void;
  remoteFailed: (failure: RemoteFailure) => void;
  error: (report: ErrorReport) => void;
}>;

const KEEP_SCREENS = 5;
const KEEP_ERRORS = 20;

let sink: Sink | null = null;
const screens: ScreenResult[] = [];
const errors: ErrorReport[] = [];

export function setSink(next: Sink | null) {
  sink = next;
  if (next === null) return;
  for (const result of screens.splice(0)) next.screen(result);
  for (const report of errors.splice(0)) next.error(report);
}

export function emitScreen(result: ScreenResult) {
  if (sink) sink.screen(result);
  else {
    screens.push(result);
    if (screens.length > KEEP_SCREENS) screens.shift();
  }
}

export function emitRemoteFailed(failure: RemoteFailure) {
  sink?.remoteFailed(failure);
}

export function emitError(report: ErrorReport) {
  if (sink) sink.error(report);
  else {
    errors.push(report);
    if (errors.length > KEEP_ERRORS) errors.shift();
  }
}

import type { App } from "vue";
import type { Router } from "vue-router";
import { emitError, type ErrorReport } from "./sink.ts";

/**
 * The one path for an error the app did not handle (a Vue render error, an unhandled rejection, a
 * window error). It normalises the value, never throws, never awaits, and does not touch what the
 * screen shows; with no collector registered the report is only kept for a late one (sink.ts).
 */
export function reportError(
  error: unknown,
  context: Readonly<{ source: ErrorReport["source"]; route?: string | null }>,
) {
  try {
    emitError({
      error:
        error instanceof Error
          ? error
          : new Error(typeof error === "string" ? error : "Unknown error"),
      source: context.source,
      route: context.route ?? null,
    });
  } catch {
    // Reporting must never cause an error of its own.
  }
}

type ErrorTarget = Pick<Window, "addEventListener" | "removeEventListener">;

function currentRoute(router: Router | undefined): string | null {
  const name = router?.currentRoute.value.name;
  return typeof name === "string" ? name : null;
}

/**
 * Wires the three places an unhandled failure can come from (qa B2, DEC-F1-1): Vue's
 * `app.config.errorHandler` (render, watcher, lifecycle and event-handler errors), the window `error`
 * event, and `unhandledrejection`. Nothing is swallowed: the window and rejection listeners do not
 * call `preventDefault`, so the browser still logs them (a `pageerror`, which the e2e fixture fails
 * on); Vue's handler replaces Vue's own logging, so it logs with `console.error` itself. All three
 * go on to `reportError`, which is where the collector (Faro, F2b) picks them up. What the person
 * sees stays whatever the screen's `ApRemote` shows. Returns a function that removes the listeners.
 */
export function installErrorHandlers(
  app: Pick<App, "config">,
  options: Readonly<{ router?: Router; target?: ErrorTarget }> = {},
): () => void {
  const target = options.target ?? window;
  const route = () => currentRoute(options.router);

  app.config.errorHandler = (error: unknown, _instance: unknown, info: string) => {
    console.error(`Unhandled error in the console (${info}):`, error);
    reportError(error, { source: "vue", route: route() });
  };

  const onError = (event: ErrorEvent) => {
    reportError(event.error ?? event.message, { source: "window", route: route() });
  };
  const onRejection = (event: PromiseRejectionEvent) => {
    reportError(event.reason, {
      source: "unhandledrejection",
      route: route(),
    });
  };
  target.addEventListener("error", onError);
  target.addEventListener("unhandledrejection", onRejection);
  return () => {
    target.removeEventListener("error", onError);
    target.removeEventListener("unhandledrejection", onRejection);
  };
}

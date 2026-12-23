import {
  initializeFaro,
  InternalLoggerLevel,
  PerformanceInstrumentation,
  SessionInstrumentation,
  ViewInstrumentation,
  WebVitalsInstrumentation,
} from "@grafana/faro-web-sdk";
import { TracingInstrumentation } from "@grafana/faro-web-tracing";
import type { Router } from "vue-router";
import type { FaroConfig } from "../config.ts";
import { setSink } from "../sink.ts";
import { createBeforeSend } from "./before-send.ts";
import { observeLongTasks } from "./longtasks.ts";
import { faroSink } from "./screen-sink.ts";
import { followRouter, pagePattern, routeSlugs, viewName } from "./views.ts";

/**
 * Starts Faro. This module is its own chunk (the SDK and OpenTelemetry), imported only when the
 * server rendered the `cadence-faro` meta tag. Left out on purpose (F1 design section 3.2): errors
 * instrumentation (errors.ts feeds `pushError`), console, CSP, frustration and user actions (they
 * record click targets), navigation (the views and the ready mark replace it).
 *
 * Long tasks come from `observeLongTasks`: the SDK has no instrumentation for them (QA-1401).
 *
 * `TracingInstrumentation` gets no CORS URL list, so `traceparent` goes on same-origin requests
 * only, which is `/api/v1` (the receiver URL itself is ignored by the SDK).
 */
export function startFaro(config: FaroConfig, router: Router) {
  const release = __CADENCE_RELEASE__;
  const faro = initializeFaro({
    url: config.url,
    app: {
      name: config.app,
      namespace: "cadence",
      environment: config.environment,
      version: release,
      release,
    },
    view: { name: viewName(router.currentRoute.value) },
    sessionTracking: {
      enabled: true,
      persistent: false,
      samplingRate: config.sampleRate,
      session: { attributes: { "cadence.stack": config.stack ?? "unknown" } },
    },
    instrumentations: [
      new PerformanceInstrumentation(),
      new WebVitalsInstrumentation(),
      new SessionInstrumentation(),
      new ViewInstrumentation(),
      new TracingInstrumentation(),
    ],
    trackResources: false,
    trackGeolocation: false,
    // Faro's own delivery failures (a receiver that is down) are not the console's errors: left on,
    // they reach `console.error` and fail every test that watches it (BUG-AU2-3).
    internalLoggerLevel: InternalLoggerLevel.OFF,
    requestCompression: true,
    ignoreUrls: [/\/socket(\/|$)/],
    beforeSend: createBeforeSend({
      slugs: () => routeSlugs(router.currentRoute.value),
      pagePattern: () => pagePattern(router.currentRoute.value),
    }),
  });
  observeLongTasks(faro.api);
  followRouter(router, (name) => faro.api.setView({ name }));
  // Results and errors that arrived before this chunk loaded are replayed by setSink.
  setSink(faroSink(faro));
  return faro;
}

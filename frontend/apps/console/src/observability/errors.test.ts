import { createApp, defineComponent, h } from "vue";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { installErrorHandlers, reportError } from "./errors.ts";
import { setSink, type ErrorReport, type Sink } from "./sink.ts";

const reports: ErrorReport[] = [];
const sink: Sink = { screen: () => {}, remoteFailed: () => {}, error: (r) => reports.push(r) };

beforeEach(() => {
  reports.length = 0;
  setSink(sink);
});
afterEach(() => {
  setSink(null);
  vi.restoreAllMocks();
});

const router = { currentRoute: { value: { name: "ops.fleet" } } } as never;

describe("reportError", () => {
  it("normalises a non-Error and never throws", () => {
    reportError("boom", { source: "window" });
    reportError({ a: 1 }, { source: "window" });
    expect(reports.map((r) => r.error.message)).toEqual(["boom", "Unknown error"]);
    expect(reports[0]?.route).toBeNull();
  });

  it("does not throw when the collector does", () => {
    setSink({
      ...sink,
      error: () => {
        throw new Error("sink down");
      },
    });
    expect(() => reportError(new Error("x"), { source: "vue" })).not.toThrow();
  });
});

describe("installErrorHandlers", () => {
  it("logs and reports a Vue error with the route name, and keeps the screen mounted", () => {
    const logged = vi.spyOn(console, "error").mockImplementation(() => {});
    const Broken = defineComponent({
      setup() {
        throw new Error("render failed");
      },
    });
    const app = createApp({ render: () => h("main", [h(Broken)]) });
    const target = new EventTarget();
    installErrorHandlers(app, { router, target });
    const root = document.createElement("div");
    expect(() => app.mount(root)).not.toThrow();
    expect(logged).toHaveBeenCalledOnce();
    expect(String(logged.mock.calls[0]?.[0])).toContain("setup function");
    expect(reports).toHaveLength(1);
    expect(reports[0]).toMatchObject({ source: "vue", route: "ops.fleet" });
    expect(reports[0]?.error.message).toBe("render failed");
    expect(root.querySelector("main")).not.toBeNull();
  });

  it("reports a window error and an unhandled rejection without cancelling them", () => {
    const target = new EventTarget();
    installErrorHandlers(createApp({}), { router, target });

    const error = new ErrorEvent("error", { error: new Error("late"), cancelable: true });
    target.dispatchEvent(error);
    const textOnly = new ErrorEvent("error", { message: "Script error.", cancelable: true });
    target.dispatchEvent(textOnly);
    const rejection = new Event("unhandledrejection", { cancelable: true });
    Object.assign(rejection, { reason: new Error("nobody caught me") });
    target.dispatchEvent(rejection);

    expect(reports.map((r) => [r.source, r.error.message, r.route])).toEqual([
      ["window", "late", "ops.fleet"],
      ["window", "Script error.", "ops.fleet"],
      ["unhandledrejection", "nobody caught me", "ops.fleet"],
    ]);
    // Not swallowed: the browser still reports them (pageerror), which the e2e fixture fails on.
    expect([error, textOnly, rejection].map((e) => e.defaultPrevented)).toEqual([
      false,
      false,
      false,
    ]);
  });

  it("works without a router and stops listening when removed", () => {
    const target = new EventTarget();
    const remove = installErrorHandlers(createApp({}), { target });
    target.dispatchEvent(new ErrorEvent("error", { error: new Error("a") }));
    remove();
    target.dispatchEvent(new ErrorEvent("error", { error: new Error("b") }));
    expect(reports.map((r) => [r.error.message, r.route])).toEqual([["a", null]]);
  });
});

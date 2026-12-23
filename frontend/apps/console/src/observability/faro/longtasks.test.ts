import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { observeLongTasks } from "./longtasks.ts";

afterEach(() => vi.unstubAllGlobals());

describe("observeLongTasks", () => {
  it("pushes one longtask event per entry with the rounded duration", () => {
    let deliver: (list: { getEntries: () => Array<{ duration: number }> }) => void = () => {};
    const disconnect = vi.fn();
    class FakeObserver {
      static supportedEntryTypes = ["longtask"];
      constructor(callback: typeof deliver) {
        deliver = callback;
      }
      observe = vi.fn();
      disconnect = disconnect;
    }
    vi.stubGlobal("PerformanceObserver", FakeObserver);
    const pushEvent = vi.fn();
    const stop = observeLongTasks({ pushEvent });
    deliver({ getEntries: () => [{ duration: 212.4 }, { duration: 51 }] });
    expect(pushEvent).toHaveBeenNthCalledWith(1, "longtask", { duration_ms: "212" });
    expect(pushEvent).toHaveBeenNthCalledWith(2, "longtask", { duration_ms: "51" });
    stop();
    expect(disconnect).toHaveBeenCalled();
  });

  it("observes nothing where the browser has no longtask entries", () => {
    vi.stubGlobal(
      "PerformanceObserver",
      class {
        static supportedEntryTypes = ["paint"];
      },
    );
    const pushEvent = vi.fn();
    observeLongTasks({ pushEvent })();
    expect(pushEvent).not.toHaveBeenCalled();
  });
});

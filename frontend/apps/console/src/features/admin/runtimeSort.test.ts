import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import RuntimeScreen from "./RuntimeScreen.vue";
import * as present from "./present.ts";

vi.mock("./present.ts", async (original) => {
  const actual = await original<typeof import("./present.ts")>();
  return { ...actual, worstFirst: vi.fn(actual.worstFirst) };
});
afterEach(() => {
  vi.unstubAllGlobals();
  vi.useRealTimers();
});

/** QA-2518 (R95): 500 missions are sorted when the read lands, not on every tick of the clock. */
const mission = (i: number) => ({
  organization: { id: "org_1", name: "Acme", slug: "acme" },
  mission: { id: `m_${i}`, name: `Mission ${i}`, slug: `m-${i}` },
  runtime: null,
  telemetry_last_received_at: null,
  technical: [],
});

describe("Runtime screen (QA-2518)", () => {
  it("sorts the missions once for the read, however often the clock re-renders it", async () => {
    vi.stubGlobal("fetch", () =>
      Promise.resolve(
        new Response(
          JSON.stringify({
            data: {
              observed_at: "2026-12-19T10:00:00Z",
              missions: Array.from({ length: 500 }, (_, i) => mission(i)),
            },
          }),
          { status: 200, headers: { "content-type": "application/json" } },
        ),
      ),
    );
    vi.useFakeTimers({ toFake: ["setTimeout", "setInterval", "clearTimeout", "clearInterval"] });
    const w = mount(RuntimeScreen);
    await vi.advanceTimersByTimeAsync(0);
    await flushPromises();
    expect(w.findAll("tbody tr").length).toBe(500);
    const sorted = vi.mocked(present.worstFirst).mock.calls.length;
    await vi.advanceTimersByTimeAsync(5_000);
    expect(vi.mocked(present.worstFirst).mock.calls.length).toBe(sorted);
    w.unmount();
  });
});

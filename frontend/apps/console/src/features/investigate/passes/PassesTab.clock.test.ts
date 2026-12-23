import { flushPromises, mount } from "@vue/test-utils";
import { computed } from "vue";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { scid } from "@/api/index.ts";
import PassesTab from "./PassesTab.vue";

/**
 * QA-5301 (R101): the Passes tab draws its Gantt from `passGantt`, which must run when a pass
 * starts or ends, not on every tick of the 1 Hz clock (the shape R53 removed from Contacts).
 */
const gantt = vi.hoisted(() => ({ calls: 0 }));
vi.mock("@/shell/index.ts", async (original) => ({
  ...(await original<typeof import("@/shell/index.ts")>()),
  useMissionScope: () =>
    computed(() => ({
      organization: { id: "org-1", slug: "reflect-orbital", name: "Reflect Orbital" },
      mission: { id: "m1", slug: "earendil", name: "Earendil" },
    })),
}));
vi.mock("@/live/index.ts", async (original) => ({
  ...(await original<typeof import("@/live/index.ts")>()),
  useMissionInvalidation: () => undefined,
}));
vi.mock("./api.ts", async (original) => ({
  ...(await original<typeof import("./api.ts")>()),
  fetchCoverage: () => new Promise(() => undefined),
  fetchRecentPasses: () => new Promise(() => undefined),
}));
vi.mock("@/features/contacts/index.ts", async (original) => {
  const real = await original<typeof import("@/features/contacts/index.ts")>();
  return {
    ...real,
    fetchPasses: () => {
      const t = Date.now();
      const pass = (id: string, start: number, end: number) => ({
        id,
        starts_at: new Date(t + start).toISOString(),
        ends_at: new Date(t + end).toISOString(),
        state: "confirmed",
        pass_phase: "scheduled",
        spacecraft_id: "sc-204",
        spacecraft: { id: "sc-204", name: "EARENDIL-204", scid: 204 },
        station: { ref: "SVL", id: "gs-svl", code: "SVB", name: "Svalbard" },
        source: { provider: "p", provider_name: "Simulator", synthetic: false },
        uplink_capable: null,
        max_elevation_deg: null,
        uplink_readiness: null,
      });
      return Promise.resolve({
        ok: true,
        value: {
          from: new Date(t - 86_400_000).toISOString(),
          to: new Date(t + 86_400_000).toISOString(),
          // Both far from "now": no pass starts or ends in the ten seconds under test.
          passes: [pass("a", 3_600_000, 3_900_000), pass("b", 7_200_000, 7_500_000)],
          unshown: [],
        },
      });
    },
    passGantt: (...args: Parameters<typeof real.passGantt>) => {
      gantt.calls += 1;
      return real.passGantt(...args);
    },
  };
});

beforeEach(() => {
  vi.useFakeTimers();
  vi.setSystemTime(Date.parse("2026-12-19T12:00:00Z"));
  gantt.calls = 0;
});
afterEach(() => vi.useRealTimers());

describe("Investigate Passes clock (QA-5301)", () => {
  it("builds the Gantt once across ten seconds of the 1 Hz clock", async () => {
    const wrapper = mount(PassesTab, {
      props: { scid: scid(204), sc: null },
      global: { stubs: { RouterLink: true } },
    });
    await flushPromises();
    expect(gantt.calls).toBeGreaterThan(0);
    const mounted = gantt.calls;
    for (let i = 0; i < 10; i += 1) await vi.advanceTimersByTimeAsync(1_000);
    expect(gantt.calls).toBe(mounted);
    wrapper.unmount();
  });
});

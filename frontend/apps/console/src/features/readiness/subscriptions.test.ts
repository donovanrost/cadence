import { flushPromises, mount } from "@vue/test-utils";
import { describe, expect, it, vi } from "vite-plus/test";
import { computed } from "vue";
import { missionId } from "@/api/index.ts";
import ReadinessScreen from "./ReadinessScreen.vue";

/** R93 (QA-2516): every area card follows the resource its data comes from. */
const subscribed: (readonly string[])[] = [];
vi.mock("@/live", () => ({
  useMissionInvalidation: (_m: unknown, resources: readonly string[]) => {
    subscribed.push(resources);
  },
}));
vi.mock("@/shell", async (original) => ({
  ...(await original<typeof import("@/shell")>()),
  useMissionScope: () =>
    computed(() => ({
      mission: { id: missionId("m-1"), name: "EARENDIL" },
      organization: { id: "org-1", capabilities: [] },
    })),
  useSession: () => ({ user: { id: "u-op" }, capabilities: [] }),
}));

/**
 * R109 (QA-10901): the resources each part of the screen reads, from `Cadence.Workspace.Readiness`
 * (`readiness.ex`, `rules.ex`) and the read the `GET /readiness` controller adds. Each resource is
 * the hint the owning write publishes (`mission_channel.ex`).
 */
const reads: Readonly<Record<string, readonly string[]>> = {
  "fleet card (spacecraft, profiles, routing counts)": ["spacecraft", "configuration"],
  "catalog card (revisions, convergence)": ["catalog", "spacecraft"],
  "comms card (transports, routing rules, framing drift)": ["configuration"],
  "stations card": ["stations"],
  "data sources card (health, bindings, managed endpoints)": ["data_sources", "spacecraft"],
  "apps card (installed settings, activation requests)": ["settings", "activations"],
  "contact planning finding (active requirements, active policy)": ["planning_setup"],
  "recent changes (configuration revisions)": ["configuration"],
};

describe("ReadinessScreen subscriptions", () => {
  async function followed(): Promise<string[]> {
    subscribed.length = 0;
    vi.stubGlobal("fetch", () => new Promise(() => undefined));
    mount(ReadinessScreen, { global: { stubs: { RouterLink: true } } });
    await flushPromises();
    vi.unstubAllGlobals();
    return subscribed.flat();
  }

  for (const [part, resources] of Object.entries(reads)) {
    it(`follows what the ${part} reads`, async () => {
      expect(await followed()).toEqual(expect.arrayContaining([...resources]));
    });
  }

  it("follows exactly the resources its cards read, and not run progress, limits or providers", async () => {
    const want = [...new Set(Object.values(reads).flat())].sort();
    expect([...(await followed())].sort()).toEqual(want);
  });

  it("does not follow contact_plans: a plan or run change is not a setup change (R113)", async () => {
    expect(await followed()).not.toContain("contact_plans");
  });
});

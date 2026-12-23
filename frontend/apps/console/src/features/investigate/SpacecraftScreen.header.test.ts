import { flushPromises, mount } from "@vue/test-utils";
import { computed } from "vue";
import { createMemoryHistory, createRouter } from "vue-router";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import SpacecraftScreen from "./SpacecraftScreen.vue";

/**
 * QA-MS301 (R116): while the one-row read is pending the header already shows its structure (so the
 * tab does not shift when the row lands). QA-9401 (R120): Investigate's alarm context goes out at
 * setup, beside the alarms read, and nothing that needs the point goes out before it answers.
 */
vi.mock("@/shell/index.ts", async (original) => ({
  ...(await original<typeof import("@/shell/index.ts")>()),
  useMissionScope: () =>
    computed(() => ({
      organization: { id: "org-1", slug: "reflect-orbital", name: "Reflect Orbital" },
      mission: { id: "m1", slug: "earendil", name: "Earendil" },
    })),
  useFleetPosture: () => computed(() => ({ limits_configured: true })),
  useSmallScreen: () => computed(() => false),
}));
vi.mock("@/live/index.ts", async (original) => ({
  ...(await original<typeof import("@/live/index.ts")>()),
  useMissionInvalidation: () => undefined,
  useConnection: () => computed(() => "live"),
}));
vi.mock("@/features/commands/access.ts", async (original) => ({
  ...(await original<typeof import("@/features/commands/access.ts")>()),
  useCommandAccess: () => ({ request: false }),
}));
vi.mock("./tail.ts", async (original) => ({
  ...(await original<typeof import("./tail.ts")>()),
  useSpacecraftTail: () => ({ tails: computed(() => new Map()) }),
}));

const asked: string[] = [];
beforeEach(() => {
  asked.length = 0;
  vi.stubGlobal("fetch", (input: string) => {
    const url = decodeURIComponent(String(input));
    asked.push(url);
    // The row read, the alarms read and the alarm context never answer.
    return url.includes("/fleet/spacecraft/") ||
      url.endsWith("/alarms") ||
      url.includes("/alarms?") ||
      url.includes("/alarm-context")
      ? new Promise<Response>(() => undefined)
      : Promise.resolve(new Response(JSON.stringify({ data: {} })));
  });
});
afterEach(() => vi.unstubAllGlobals());

async function open(tab: string) {
  const blank = { render: () => null };
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/fleet", name: "ops.fleet", component: blank },
      { path: "/timeline", name: "ops.timeline", component: blank },
      { path: "/contacts", name: "ops.contacts", component: blank },
      { path: "/telemetry", name: "ops.telemetry", component: blank },
      { path: "/protocol", name: "ops.protocol", component: blank },
      { path: "/commands/new", name: "ops.commands.new", component: blank },
      { path: "/setup/:spacecraftId", name: "setup.spacecraft.one", component: blank },
      {
        path: "/spacecraft/:scId(\\d+)/:tab?",
        name: "ops.spacecraft",
        component: blank,
      },
    ],
  });
  await router.push(`/spacecraft/204/${tab}`);
  const wrapper = mount(SpacecraftScreen, { global: { plugins: [router] } });
  await flushPromises();
  return wrapper;
}

describe("the Spacecraft header holds its place (QA-MS301)", () => {
  it("renders its structure while the row is still being read", async () => {
    const wrapper = await open("investigate");
    expect(wrapper.find('nav[aria-label="Spacecraft sections"]').exists()).toBe(true);
    expect(wrapper.findAll("h1")).toHaveLength(1);
    expect(wrapper.find("h1").text()).toContain("SCID 204");
    expect(wrapper.text()).not.toContain("LOADING SPACECRAFT");
    expect(wrapper.text()).toContain("SCID");
  });
});

describe("Investigate's alarm context (QA-9401)", () => {
  it("is issued at setup, while the alarms read is pending, and holds the cleared read back", async () => {
    await open("investigate");
    expect(asked.some((u) => u.includes("/alarms"))).toBe(true);
    expect(asked.some((u) => u.includes("/spacecraft/scid:204/alarm-context"))).toBe(true);
    expect(asked.some((u) => u.includes("/alarm-episodes") && u.includes("state=cleared"))).toBe(
      false,
    );
  });
});

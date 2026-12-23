import { flushPromises, mount } from "@vue/test-utils";
import { computed } from "vue";
import { createMemoryHistory, createRouter } from "vue-router";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import SpacecraftScreen from "./SpacecraftScreen.vue";

/**
 * QA-5002 (R94): the Spacecraft detail's tabs start their reads with the one-row read, all by
 * `scid:<n>`, so the critical path is one request deep. The row read is held pending here: a tab
 * that waited for it would issue nothing.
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
    // The one-row read never answers; everything else answers with a body no reader accepts,
    // which is enough: this test counts the requests, not the screens.
    return url.includes("/fleet/spacecraft/")
      ? new Promise<Response>(() => undefined)
      : Promise.resolve(new Response(JSON.stringify({ data: {} })));
  });
});
afterEach(() => vi.unstubAllGlobals());

const tabs = [
  ["investigate", "/alarms"],
  ["telemetry", "/telemetry/points"],
  ["uplink", "/spacecraft/scid:204/uplink"],
  ["passes", "/spacecraft/scid:204/passes"],
  ["configuration", "/spacecraft/scid:204/configuration"],
  ["history", "/spacecraft/scid:204/alarm-episodes"],
  ["points", "/spacecraft/scid:204/point-conditions"],
] as const;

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
  mount(SpacecraftScreen, { global: { plugins: [router] } });
  await flushPromises();
}

describe("the Spacecraft detail tabs read by SCID (QA-5002)", () => {
  it.each(tabs)("%s asks for its data while the row is still being read", async (tab, path) => {
    await open(tab);
    expect(asked.some((u) => u.includes("/fleet/spacecraft/scid:204"))).toBe(true);
    const own = asked.filter((u) => u.includes(path));
    expect(own.length).toBeGreaterThan(0);
    expect(own.every((u) => u.includes("scid:204"))).toBe(true);
    // No read by a spacecraft id: none exists before the row lands.
    expect(
      asked.filter(
        (u) => /spacecraft_id=(?!scid:)|spacecraft\/(?!scid:)/.test(u) && !u.includes("/fleet/"),
      ),
    ).toEqual([]);
  });
});

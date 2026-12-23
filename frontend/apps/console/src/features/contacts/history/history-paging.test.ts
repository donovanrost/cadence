import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { computed, ref } from "vue";
import { createMemoryHistory, createRouter } from "vue-router";
import { missionId } from "@/api/index.ts";
import HistoryScreen from "./HistoryScreen.vue";

/** Live invalidations HistoryScreen registers, so a test can send one ("contacts"). */
const invalidate: (() => void)[] = [];
vi.mock("@/live", async (original) => ({
  ...(await original<typeof import("@/live")>()),
  useMissionInvalidation: (_m: unknown, topics: readonly string[], cb: () => void) => {
    if (topics.includes("contacts")) invalidate.push(cb);
  },
}));
vi.mock("@/live/index.ts", async (original) => ({
  ...(await original<typeof import("@/live/index.ts")>()),
  useMissionInvalidation: (_m: unknown, topics: readonly string[], cb: () => void) => {
    if (topics.includes("contacts")) invalidate.push(cb);
  },
}));
const shell = vi.hoisted(() => ({
  scope: {
    mission: { id: "m-1", name: "EARENDIL" },
    organization: { id: "org-1", capabilities: [] },
  },
  session: { user: { id: "u-op" }, capabilities: [] },
}));
vi.mock("@/shell/index.ts", async (original) => ({
  ...(await original<typeof import("@/shell/index.ts")>()),
  useMissionScope: () =>
    computed(() => ({ ...shell.scope, mission: { ...shell.scope.mission, id: missionId("m-1") } })),
  useSmallScreen: () => ref(false),
  useSession: () => shell.session,
}));
vi.mock("@/shell", async (original) => ({
  ...(await original<typeof import("@/shell")>()),
  useMissionScope: () =>
    computed(() => ({ ...shell.scope, mission: { ...shell.scope.mission, id: missionId("m-1") } })),
  useSmallScreen: () => ref(false),
  useSession: () => shell.session,
}));
vi.mock("@/features/fleet/index.ts", async (original) => ({
  ...(await original<typeof import("@/features/fleet/index.ts")>()),
  // The spacecraft filter searches the server; its own tests are the picker's.
  SpacecraftPicker: { template: "<span />" },
  useSpacecraftNames: () => ({ nameOf: () => null }),
}));
afterEach(() => {
  vi.unstubAllGlobals();
  invalidate.length = 0;
});

/**
 * #907: History reads the week a page at a time (Load more by meta.next_cursor), says how many of
 * the whole filtered week are shown (the server's counts, not the rows loaded), and keeps the rows
 * when a refresh fails, saying so. Synthetic: 250 booked passes, 200 a page.
 */
const TOTAL = 250;
const row = (i: number) => ({
  id: `res-${i}`,
  kind: "contact",
  state: "completed",
  pass_phase: null,
  delivery_state: null,
  spacecraft_id: "sc-312",
  spacecraft: { id: "sc-312", name: "EARENDIL-312", scid: 312 },
  station: { ref: "FBK", id: "gs-fbk", code: "FBK", name: "Fairbanks" },
  antenna: null,
  starts_at: new Date(Date.parse("2026-11-12T20:00:00Z") - i * 60_000).toISOString(),
  ends_at: new Date(Date.parse("2026-11-12T20:05:00Z") - i * 60_000).toISOString(),
  uplink_capable: null,
  source: { provider: "p", provider_name: "Simulator", synthetic: true },
  max_elevation_deg: null,
  elevation_source: null,
  predicted_pass_id: null,
  plan: null,
  history_state: "ended",
});
const zero = {
  requesting: 0,
  requested: 0,
  confirmed: 0,
  in_contact: 0,
  ended: 0,
  rejected: 0,
  unknown: 0,
  canceling: 0,
  canceled: 0,
  not_started: 0,
};

function server(fail: () => boolean) {
  const asked: URL[] = [];
  vi.stubGlobal("fetch", (input: string) => {
    const url = new URL(input, "http://x");
    if (!url.pathname.endsWith("/passes"))
      return Promise.resolve(new Response("{}", { status: 404 }));
    asked.push(url);
    if (fail()) return Promise.resolve(new Response("{}", { status: 503 }));
    const from = Number(url.searchParams.get("cursor") ?? "0");
    const to = Math.min(from + 200, TOTAL);
    return Promise.resolve(
      new Response(
        JSON.stringify({
          data: {
            passes: Array.from({ length: to - from }, (_, i) => row(from + i)),
            counts: {
              total: TOTAL,
              booked: TOTAL,
              hand_started: 0,
              in_contact: 0,
              upcoming: 0,
              synthetic: TOTAL,
            },
            history_counts: { ...zero, ended: TOTAL },
          },
          meta: { next_cursor: to < TOTAL ? String(to) : null },
        }),
      ),
    );
  });
  return asked;
}

async function screen() {
  const stub = { template: "<div />" };
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      // oxlint-disable-next-line typescript/no-unsafe-assignment -- vue-tsc checks the SFC; the lint type service can't resolve .vue imports.
      { path: "/history", name: "ops.contacts.history", component: HistoryScreen },
      { path: "/", name: "ops.contacts", component: stub },
      { path: "/plan", name: "ops.contacts.plan", component: stub },
      { path: "/review", name: "ops.contacts.review", component: stub },
      { path: "/timeline", name: "ops.timeline", component: stub },
    ],
  });
  await router.push("/history?week=2026-11-09");
  // The drawer reads one pass; it isn't what this test is about.
  const w = mount(
    { template: "<RouterView />" },
    { global: { plugins: [router], stubs: { HistoryDrawer: true } } },
  );
  await flushPromises();
  return w;
}

describe("History pages (#907)", () => {
  it("shows a page of the whole week's count, and Load more reads the next by the cursor", async () => {
    const asked = server(() => false);
    const w = await screen();
    expect(w.text()).toContain("200 of 250 shown");
    expect(w.text()).toContain("250 PASSES");
    expect(asked[0]?.searchParams.get("view")).toBe("history");
    const more = w.findAll("button").find((b) => b.text() === "Load more");
    await more?.trigger("click");
    await flushPromises();
    expect(w.text()).toContain("250 of 250 shown");
    expect(asked.map((u) => u.searchParams.get("cursor"))).toEqual([null, "200"]);
    w.unmount();
  });

  it("keeps the rows and says so when a live refresh fails", async () => {
    let down = false;
    server(() => down);
    const w = await screen();
    down = true;
    for (const cb of invalidate) cb();
    await flushPromises();
    expect(w.text()).toContain("Couldn't refresh the history");
    expect(w.text()).toContain("200 of 250 shown");
    w.unmount();
  });
});

import { flushPromises, mount } from "@vue/test-utils";
import { computed, shallowRef } from "vue";
import { createMemoryHistory, createRouter } from "vue-router";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { pointId, spacecraftId, scid } from "@/api/index.ts";
import AlarmsScreen from "./AlarmsScreen.vue";
import { episodeFixture } from "./fixtures.ts";
import * as list from "./list.ts";
import * as fleet from "@/features/fleet/index.ts";

/**
 * QA-2408: the rows are built once per change of the data, not per render, and the 1 Hz clock does
 * not rebuild them. Counted through `alarmRows`, the one function that builds them.
 */
const screen = vi.hoisted(() => ({ small: false }));
vi.mock("@/shell/index.ts", async (original) => ({
  ...(await original<typeof import("@/shell/index.ts")>()),
  useMissionScope: () =>
    computed(() => ({
      organization: { id: "org-1", slug: "reflect-orbital", name: "Reflect Orbital" },
      mission: { id: "m1", slug: "earendil", name: "Earendil" },
    })),
  useSmallScreen: () => computed(() => screen.small),
  useFleetPosture: () => computed(() => ({ limits_configured: true })),
}));
vi.mock("@/features/fleet/index.ts", async (original) => ({
  ...(await original<typeof import("@/features/fleet/index.ts")>()),
  // QA-5003: the screen reads no fleet rows; a call here is the regression.
  useFleetRows: vi.fn(),
  useSpacecraftNames: () => ({
    nameOf: () => null,
    state: shallowRef({ status: "ready", value: new Map(), receivedAt: new Date() }),
    retry: () => undefined,
  }),
}));
const feed = vi.hoisted(() => ({ active: null as unknown }));
vi.mock("./useAlarms.ts", async () => {
  const { shallowRef: ref } = await import("vue");
  const closed = { status: "loading" } as const;
  return {
    useActiveEpisodes: () => ({
      state: feed.active,
      refetch: () => undefined,
      more: () => Promise.resolve(),
    }),
    useClearedEpisodes: () => ({
      state: ref(closed),
      refetch: () => undefined,
      more: () => Promise.resolve(),
    }),
  };
});
vi.mock("./list.ts", async (original) => {
  const actual = await original<typeof import("./list.ts")>();
  return { ...actual, alarmRows: vi.fn(actual.alarmRows) };
});

const episodes = (n: number) =>
  Array.from({ length: n }, (_, i) =>
    episodeFixture({
      id: `alarm_episode_${i}`,
      spacecraft_id: spacecraftId(`sc-${i}`),
      spacecraft: {
        id: spacecraftId(`sc-${i}`),
        name: `EARENDIL-${i}`,
        scid: scid(i + 1),
        plane: i % 3,
        in_contact: false,
        next_aos_at: null,
      },
      point: { id: pointId(`EPS.P${i % 7}`), name: `P${i % 7}`, unit: "V" },
    }),
  );
const ready = (items: ReturnType<typeof episodes>) => ({
  status: "ready" as const,
  receivedAt: new Date(),
  value: { items, next: null, meta: { summary: { active: items.length, latest_change: null } } },
});

async function mountScreen(small = false) {
  screen.small = small;
  const blank = { render: () => null };
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/alarms", name: "ops.alarms", component: blank },
      { path: "/spacecraft/:scId/:tab?", name: "ops.spacecraft", component: blank },
    ],
  });
  await router.push("/alarms");
  const wrapper = mount(AlarmsScreen, { global: { plugins: [router] }, attachTo: document.body });
  await flushPromises();
  return wrapper;
}

describe("Alarms builds its rows once per change (QA-2408)", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    // A fixed instant 10 s past a minute: the screen's one-minute clock cannot cross a step during
    // the test's 5 s (BUG-ORCH-7: a real start time near a minute boundary rebuilt the rows).
    vi.setSystemTime(new Date("2026-11-08T03:00:10Z"));
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("builds the list once, not four times per render, and not on the 1 Hz tick", async () => {
    feed.active = shallowRef(ready(episodes(200)));
    const rows = vi.mocked(list.alarmRows);
    rows.mockClear();
    const wrapper = await mountScreen();
    const built = rows.mock.calls.length;
    // The rows, and nothing built again by the template; no filter is on, so no picker line either.
    expect(built).toBeLessThanOrEqual(2);
    await vi.advanceTimersByTimeAsync(5_000);
    expect(rows.mock.calls.length).toBe(built);
    wrapper.unmount();
  });

  it("reads no fleet rows for 100 episodes: names, plane and contact come with them (QA-5003)", async () => {
    feed.active = shallowRef(ready(episodes(100)));
    const wrapper = await mountScreen();
    expect(vi.mocked(fleet.useFleetRows)).not.toHaveBeenCalled();
    expect(wrapper.text()).toContain("EARENDIL-5");
    wrapper.unmount();
  });

  it("mounts one list for the viewport, never the table and the phone list together", async () => {
    feed.active = shallowRef(ready(episodes(5)));
    const desktop = await mountScreen(false);
    expect(desktop.find("table").exists()).toBe(true);
    expect(desktop.find('ul[aria-label="Alarms"]').exists()).toBe(false);
    desktop.unmount();
    const phone = await mountScreen(true);
    expect(phone.find("table").exists()).toBe(false);
    expect(phone.find('ul[aria-label="Alarms"]').exists()).toBe(true);
    phone.unmount();
  });

  it("builds 1,000 and 2,000 alarm rows well inside a frame budget (client CPU, a loaded laptop)", () => {
    for (const size of [1_000, 2_000]) {
      const items = episodes(size);
      const start = performance.now();
      list.groupAlarmRows(
        list.alarmRows(items, "new", null, new Date("2026-11-08T03:00:00Z")),
        new Set(),
      );
      expect(performance.now() - start).toBeLessThan(100);
    }
  });
});

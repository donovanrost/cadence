import { flushPromises, mount } from "@vue/test-utils";
import { toValue, type MaybeRefOrGetter } from "vue";
import { createMemoryHistory, createRouter } from "vue-router";
import { describe, expect, it, vi } from "vite-plus/test";
import FleetScreen from "./FleetScreen.vue";

const screen = vi.hoisted(() => ({ small: false }));
vi.mock("@/shell/index.ts", async (original) => {
  const { computed } = await import("vue");
  return {
    ...(await original<typeof import("@/shell/index.ts")>()),
    useMissionScope: () =>
      computed(() => ({
        organization: { id: "org-1", slug: "reflect-orbital", name: "Reflect Orbital" },
        mission: { id: "m1", slug: "earendil", name: "Earendil" },
      })),
    useSmallScreen: () => computed(() => screen.small),
  };
});
const roster = vi.hoisted(() => ({
  options: [] as { query?: unknown }[],
  more: vi.fn(),
  /** The layout the matrix view reads (null: not read yet). */
  layout: null as null | { observed_at: string; rows: readonly unknown[] },
}));
vi.mock("./useFleetRoster.ts", async () => {
  const { computed } = await import("vue");
  const {
    fleetOf: fleet,
    matchedCountsOf: matchedOf,
    spacecraftRow: row,
  } = await import("./fixtures.test-support.ts");
  const rows = Array.from({ length: 50 }, (_, i) => row(i + 1));
  // The server counts the rows the filter keeps: here 7 critical of the 50.
  const kept = rows.map((sc, i) => (i < 7 ? { ...sc, state: "critical" as const } : sc));
  const value = {
    ...fleet(rows),
    matched: 300,
    matchedCounts: {
      ...matchedOf(kept),
      total: 7,
      nominal: 0,
      critical: 7,
      fresh: 7,
      in_contact: 2,
    },
    nextCursor: "next",
  };
  return {
    useFleetRoster: (_m: unknown, options: { query?: unknown }) => {
      roster.options.push(options);
      return {
        state: computed(() => ({ status: "ready", value, receivedAt: new Date() })),
        layout: computed(() =>
          roster.layout === null
            ? { status: "loading" }
            : { status: "ready", value: roster.layout, receivedAt: new Date() },
        ),
        heardAt: () => null,
        refetch: () => undefined,
        loadMore: roster.more,
        loadingMore: computed(() => false),
      };
    },
  };
});
vi.mock("@/features/profiles/index.ts", () => ({
  fetchProfiles: () => Promise.resolve({ ok: true, value: [] }),
}));

async function fleetScreen(small: boolean, url = "/fleet") {
  screen.small = small;
  const blank = { render: () => null };
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/fleet", name: "ops.fleet", component: blank },
      { path: "/spacecraft/:scId/:tab?", name: "ops.spacecraft", component: blank },
    ],
  });
  await router.push(url);
  const w = mount(FleetScreen, { global: { plugins: [router] }, attachTo: document.body });
  await flushPromises();
  return w;
}

/**
 * #176 follow-up (Fleet's longest task): one list for the viewport. The phone's list renders a
 * link per craft; hidden with CSS on a desktop it still cost Fleet's first render at 1,000.
 */
describe("FleetScreen's table view", () => {
  it("mounts only the table on a desktop, never the phone's row list", async () => {
    const w = await fleetScreen(false);
    expect(w.find('ul[aria-label="Fleet"]').exists()).toBe(false);
    expect(w.find("table").exists()).toBe(true);
    w.unmount();
  });

  it("mounts only the row list on a phone", async () => {
    const w = await fleetScreen(true);
    expect(w.find('ul[aria-label="Fleet"]').exists()).toBe(true);
    expect(w.find("table").exists()).toBe(false);
    w.unmount();
  });
});

/** R61: the action queue's "Show all N in Fleet" link is `/fleet?state=…&plane=…`; the server filters. */
describe("FleetScreen's filters and pages", () => {
  it("asks the server for the state and plane in the URL, the way the queue's link says them", async () => {
    roster.options.length = 0;
    const w = await fleetScreen(false, "/fleet?state=stale,never_heard&plane=3&q=31&contact=1");
    const options = roster.options.at(-1);
    expect(toValue(options?.query as MaybeRefOrGetter<unknown>)).toEqual({
      states: ["stale", "never_heard"],
      plane: 3,
      profile: null,
      contact: true,
      q: "31",
    });
    w.unmount();
  });

  it("shows a page of 50 of the 300 that match, and Show more reads the next", async () => {
    const w = await fleetScreen(false);
    const more = w.findAll("button").find((b) => b.text() === "Show more (50 of 300)");
    expect(more?.exists()).toBe(true);
    await more?.trigger("click");
    expect(roster.more).toHaveBeenCalledTimes(1);
    w.unmount();
  });
});

/** R66 (QA-5005): under a filter the stat strip counts the spacecraft the filter keeps, and says so. */
describe("FleetScreen's stat strip", () => {
  it("shows the mission's counts, with no filter line, when nothing is filtered", async () => {
    const w = await fleetScreen(false);
    expect(w.find('[data-testid="strip-scope"]').exists()).toBe(false);
    expect(w.find('[aria-label="Fleet status"]').exists()).toBe(true);
    expect(w.text()).toContain("Nominal50/50");
    w.unmount();
  });

  it("shows the counts of the filter, labelled, while the filter is on", async () => {
    const w = await fleetScreen(false, "/fleet?state=critical");
    expect(w.get('[data-testid="strip-scope"]').text()).toBe(
      "Counts for critical · 7 of 50 spacecraft",
    );
    expect(w.find('[aria-label="Fleet status for critical"]').exists()).toBe(true);
    expect(w.text()).toContain("Critical7");
    expect(w.text()).toContain("In contact2");
    expect(w.text()).toContain("in this filter");
    expect(w.text()).toContain("Nominal0/7");
    // The title keeps the mission's total next to what matched.
    expect(w.get("h1").text()).toBe("300 of 50 spacecraft");
    w.unmount();
  });
});

/** R66 (QA-5006): the matrix dims what every filter leaves out, the profile's too, over the layout it holds. */
describe("FleetScreen's matrix view", () => {
  it("dims the cells outside a profile filter, from the layout rows", async () => {
    const { layoutOf, spacecraftRow } = await import("./fixtures.test-support.ts");
    const other = { id: "profile-other", name: "Other", version: 1 };
    roster.layout = {
      observed_at: "2026-11-08T02:41:17Z",
      rows: [
        layoutOf(spacecraftRow(1)),
        layoutOf(spacecraftRow(2, { profile: other })),
        layoutOf(spacecraftRow(3, { profile: other })),
      ],
    };
    const w = await fleetScreen(false, "/fleet?view=matrix&profile=profile-other");
    const cells = w.findAll("[data-sc]");
    expect(cells).toHaveLength(3);
    expect(cells.filter((c) => c.classes().includes("opacity-25"))).toHaveLength(1);
    expect(cells[0]?.classes()).toContain("opacity-25");
    roster.layout = null;
    w.unmount();
  });

  it("says the first 20,000 of 20,003 spacecraft when the layout was cut (QA-2416)", async () => {
    const { cutLayoutOf } = await import("./fixtures.test-support.ts");
    roster.layout = await cutLayoutOf(3);
    const w = await fleetScreen(false, "/fleet?view=matrix");
    expect(w.text()).toContain("Showing the first 20,000 of 20,003 spacecraft.");
    roster.layout = null;
    w.unmount();
  });
});

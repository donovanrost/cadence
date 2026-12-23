import { flushPromises, mount } from "@vue/test-utils";
import { computed } from "vue";
import { createMemoryHistory, createRouter } from "vue-router";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import MobileAlarmScreen from "./MobileAlarmScreen.vue";

/**
 * QA-MS302 (R117): the phone's spacecraft page issues "Your GO" (the awaiting groups for the
 * SCID) and the people names at setup, beside the row read, so the page is one request deep. The
 * row read is held pending: a block that waited for it would issue nothing.
 */
vi.mock("@/shell/index.ts", async (original) => ({
  ...(await original<typeof import("@/shell/index.ts")>()),
  useMissionScope: () =>
    computed(() => ({
      organization: { id: "org-1", slug: "reflect-orbital", name: "Reflect Orbital" },
      mission: { id: "m1", slug: "earendil", name: "Earendil" },
    })),
  useSession: () => ({ user: { id: "user-1" } }),
  useMobileHeader: () => undefined,
}));
vi.mock("@/live/index.ts", async (original) => ({
  ...(await original<typeof import("@/live/index.ts")>()),
  useMissionInvalidation: () => undefined,
  useConnection: () => computed(() => "live"),
}));

const asked: string[] = [];
beforeEach(() => {
  asked.length = 0;
  vi.stubGlobal("fetch", (input: string) => {
    const url = decodeURIComponent(String(input));
    asked.push(url);
    return url.includes("/fleet/spacecraft/")
      ? new Promise<Response>(() => undefined)
      : Promise.resolve(new Response(JSON.stringify({ data: {} })));
  });
});
afterEach(() => vi.unstubAllGlobals());

async function open() {
  const blank = { render: () => null };
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/alarms", name: "ops.alarms", component: blank },
      { path: "/spacecraft/:scId(\\d+)/:tab?", name: "ops.spacecraft", component: blank },
    ],
  });
  await router.push("/spacecraft/204");
  mount(MobileAlarmScreen, { global: { plugins: [router] } });
  await flushPromises();
}

describe("the phone spacecraft page reads at setup (QA-MS302)", () => {
  it("asks for the people and the awaiting groups by SCID while the row is pending", async () => {
    await open();
    expect(asked.some((u) => u.includes("/fleet/spacecraft/scid:204"))).toBe(true);
    expect(asked.some((u) => u.includes("/organizations/org-1/people"))).toBe(true);
    const groups = asked.filter((u) => u.includes("/command-groups"));
    expect(groups).toHaveLength(1);
    expect(groups[0]).toMatch(/\/command-groups\/awaiting-go\?target=scid:204$/);
  });

  it("Your GO issues one read, and shows the request it answers with (QA-11701)", async () => {
    const { groupOf } = await import("@/features/commands/groups/fixtures.ts");
    const review = {
      valid: true,
      digest: "d",
      members: 1,
      second_go_required: true,
      targets: [],
      checks: [],
    };
    vi.stubGlobal("fetch", (input: string) => {
      const url = decodeURIComponent(String(input));
      asked.push(url);
      if (url.includes("/fleet/spacecraft/")) return new Promise<Response>(() => undefined);
      const body = url.includes("/awaiting-go")
        ? { group: groupOf({ id: "grp-1" }), review, holds: [] }
        : {};
      return Promise.resolve(new Response(JSON.stringify({ data: body })));
    });
    await open();
    expect(asked.filter((u) => u.includes("/command-groups"))).toHaveLength(1);
  });
});

describe("the phone alarm tab reads one context for the point's reads (QA-9401)", () => {
  async function fixtures() {
    return await import("@/features/investigate/alarmContext.fixtures.ts");
  }
  function serve(answer: (url: string) => unknown) {
    vi.stubGlobal("fetch", (input: string) => {
      const url = decodeURIComponent(String(input));
      asked.push(url);
      if (url.includes("/fleet/spacecraft/")) return new Promise<Response>(() => undefined);
      const body = answer(url);
      return Promise.resolve(
        body === "fail"
          ? new Response("{}", { status: 500 })
          : new Response(JSON.stringify({ data: body ?? {} })),
      );
    });
  }
  const alarms = (row: unknown) => ({
    observed_at: "2026-12-20T06:00:00Z",
    summary: { active: 1, critical: 1, caution: 0, latest_transition_at: null },
    total: 1,
    alarms: [row],
  });

  it("asks for the context at setup, by SCID, with the sister count, while the row is pending", async () => {
    await open();
    const ctx = asked.filter((u) => u.includes("/alarm-context"));
    expect(ctx).toHaveLength(1);
    expect(ctx[0]).toContain("/spacecraft/scid:204/alarm-context");
    expect(ctx[0]).toMatch(/sisters=1/);
    expect(ctx[0]).toMatch(/max_points=400/);
  });

  it("then reads no history, limits, episode or sister list of its own", async () => {
    const f = await fixtures();
    serve((url) =>
      url.includes("/alarm-context")
        ? f.alarmContextBody({ sisters: { plane: 3, total: 2 } })
        : url.includes("/alarms?")
          ? alarms(f.alarmRow)
          : null,
    );
    await open();
    expect(asked.filter((u) => /\/telemetry\/points\/|\/limits\/points\//.test(u))).toEqual([]);
    expect(asked.some((u) => /\/alarm-episodes\/ep-1/.test(u))).toBe(false);
    expect(asked.some((u) => u.includes("plane=") && u.includes("point_id="))).toBe(false);
  });

  it("reads them itself when the context failed", async () => {
    const f = await fixtures();
    serve((url) =>
      url.includes("/alarm-context")
        ? "fail"
        : url.includes("/alarms?")
          ? alarms(f.alarmRow)
          : url.includes("/telemetry/points/")
            ? f.historyBody
            : null,
    );
    await open();
    expect(asked.filter((u) => u.includes("/telemetry/points/EPS.VBAT/history"))).toHaveLength(1);
    expect(asked.filter((u) => u.includes("/limits/points/EPS.VBAT/intervals"))).toHaveLength(1);
  });
});

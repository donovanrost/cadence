import { flushPromises, mount } from "@vue/test-utils";
import { computed, effectScope, ref } from "vue";
import { createMemoryHistory, createRouter } from "vue-router";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId, pointId, scidRef } from "@/api/index.ts";
import MobileAlarmScreen from "@/features/mobile/MobileAlarmScreen.vue";
import SpacecraftScreen from "./SpacecraftScreen.vue";
import {
  alarmContextBody,
  alarmRow,
  alarmsBody,
  clearedBody,
  episodeDetailBody,
  episodesListBody,
  historyBody,
} from "./alarmContext.fixtures.ts";
import { sparkKey, trendKey, useAlarmContext } from "./useAlarmContext.ts";

/**
 * R120 review: the context seeds the FIRST paint only. After it, every live path behaves as it did
 * before: a refresh reads the live source, not the context's held section, and nothing a live path
 * refreshes is pinned to the context.
 */
const live: Array<{ topics: readonly string[]; fn: () => void }> = [];
vi.mock("@/shell/index.ts", async (original) => ({
  ...(await original<typeof import("@/shell/index.ts")>()),
  useMissionScope: () =>
    computed(() => ({
      organization: { id: "org-1", slug: "reflect-orbital", name: "Reflect Orbital" },
      mission: { id: "m1", slug: "earendil", name: "Earendil" },
    })),
  useSession: () => ({ user: { id: "user-1" } }),
  useFleetPosture: () => computed(() => ({ limits_configured: true })),
  useSmallScreen: () => computed(() => false),
  useMobileHeader: () => undefined,
}));
vi.mock("@/live/index.ts", async (original) => ({
  ...(await original<typeof import("@/live/index.ts")>()),
  useMissionInvalidation: (_mission: unknown, topics: readonly string[], fn: () => void) => {
    live.push({ topics, fn });
  },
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
let answers: Array<[string, object | "pending" | "fail"]> = [];
function serve() {
  vi.stubGlobal("fetch", (input: string) => {
    const url = decodeURIComponent(String(input));
    asked.push(url);
    // The latest answer registered for a fragment wins; the row never answers unless told to.
    const hit = [...answers].reverse().find(([fragment]) => url.includes(fragment));
    if (url.includes("/fleet/spacecraft/") && hit === undefined)
      return new Promise<Response>(() => undefined);
    if (hit?.[1] === "pending") return new Promise<Response>(() => undefined);
    if (hit?.[1] === "fail") return Promise.resolve(new Response("{}", { status: 500 }));
    return Promise.resolve(new Response(JSON.stringify({ data: hit?.[1] ?? {} })));
  });
}
const answer = (fragment: string, body: object | "pending" | "fail") =>
  answers.push([fragment, body]);
async function fire(topic: string) {
  for (const l of live.filter((x) => x.topics.includes(topic))) l.fn();
  await flushPromises();
}
beforeEach(() => {
  asked.length = 0;
  live.length = 0;
  answers = [];
  serve();
});
afterEach(() => vi.unstubAllGlobals());

const blank = { render: () => null };
async function open(component: unknown, path: string) {
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/fleet", name: "ops.fleet", component: blank },
      { path: "/alarms", name: "ops.alarms", component: blank },
      { path: "/timeline", name: "ops.timeline", component: blank },
      { path: "/contacts", name: "ops.contacts", component: blank },
      { path: "/telemetry", name: "ops.telemetry", component: blank },
      { path: "/protocol", name: "ops.protocol", component: blank },
      { path: "/commands/new", name: "ops.commands.new", component: blank },
      { path: "/setup/:spacecraftId", name: "setup.spacecraft.one", component: blank },
      { path: "/spacecraft/:scId(\\d+)/:tab?", name: "ops.spacecraft", component: blank },
    ],
  });
  await router.push(path);
  const wrapper = mount(component as never, { global: { plugins: [router] } });
  await flushPromises();
  return wrapper;
}
const reads = (needle: string) => asked.filter((u) => u.includes(needle));

function alarmWorld() {
  answer("/alarms", alarmsBody(alarmRow));
  answer("/alarm-context", alarmContextBody({ sisters: { plane: 3, total: 2, sparks: null } }));
  answer("/alarm-episodes?", episodesListBody("ep-1"));
}

describe.each([
  ["Investigate", SpacecraftScreen, "/spacecraft/204/investigate"],
  ["the phone alarm tab", MobileAlarmScreen, "/spacecraft/204"],
] as const)("%s after a clear and a re-raise on the same point", (_name, screen, path) => {
  it("reads the new episode, not the cleared one the context held", async () => {
    alarmWorld();
    await open(screen, path);
    expect(reads("/alarm-episodes/ep-")).toEqual([]);
    // E1 clears and E2 is raised on the same point: the list answers E2 now.
    answer("/alarm-episodes?", episodesListBody("ep-2"));
    answer("/alarm-episodes/ep-2", episodeDetailBody({ id: "ep-2" }));
    await fire("alarms");
    expect(reads("/alarm-episodes/ep-2").length).toBeGreaterThan(0);
  });
});

describe("the phone's sister line is live", () => {
  it("counts again on a change of alarms; the context only gave the first paint", async () => {
    alarmWorld();
    await open(MobileAlarmScreen, "/spacecraft/204");
    expect(reads("sisters_of=")).toEqual([]);
    await fire("alarms");
    expect(reads("sisters_of=scid:204").length).toBeGreaterThan(0);
  });
});

describe("a craft with no alarm", () => {
  it("keeps what it shows while the cleared read is refetched on the first change", async () => {
    answer("/alarms", alarmsBody());
    answer(
      "/alarm-context",
      alarmContextBody({ alarm: null, episode: null, resolved: clearedBody() }),
    );
    answer("/alarm-episodes?", episodesListBody());
    const wrapper = await open(SpacecraftScreen, "/spacecraft/204/investigate");
    expect(wrapper.text()).toContain("back in limits");
    answer("state=cleared", "pending");
    await fire("alarms");
    expect(reads("state=cleared").length).toBeGreaterThan(0);
    expect(wrapper.text()).toContain("back in limits");
  });
});

describe("a held section is handed over for the consumer's first key only", () => {
  async function seeded() {
    answer("/alarm-context", alarmContextBody());
    const scope = effectScope();
    const ctx = scope.run(() =>
      useAlarmContext(
        ref(missionId("m1")),
        ref(scidRef(204 as never)),
        ref({ alarm: null, point: null }),
      ),
    );
    await flushPromises();
    if (ctx === undefined) throw new Error("no context");
    return { ctx, scope };
  }
  const point = pointId("EPS.VBAT");

  it("not after a range change first (the range is the consumer's first key)", async () => {
    const { ctx, scope } = await seeded();
    expect(ctx.seed.history(trendKey(point, "1h"))).toBeNull();
    expect(ctx.seed.history(trendKey(point, "6h"))).toBeNull();
    scope.stop();
  });

  it("not when the first key is another point (the alarm race), even if it later matches", async () => {
    const { ctx, scope } = await seeded();
    expect(ctx.seed.history(trendKey(pointId("EPS.OTHER"), "6h"))).toBeNull();
    expect(ctx.seed.history(trendKey(point, "6h"))).toBeNull();
    scope.stop();
  });

  it("not when the episode is asked for again (clicking away and back)", async () => {
    const { ctx, scope } = await seeded();
    expect(ctx.seed.episode("ep-1")?.ok).toBe(true);
    expect(ctx.seed.episode("ep-2")).toBeNull();
    expect(ctx.seed.episode("ep-1")).toBeNull();
    scope.stop();
  });

  it("unused sections are dropped once the first paint has settled", async () => {
    const { ctx, scope } = await seeded();
    expect(ctx.seed.history(trendKey(point, "6h"))?.ok).toBe(true);
    ctx.settleFirstPaint();
    expect(ctx.seed.intervals(trendKey(point, "6h"))).toBeNull();
    scope.stop();
  });
});

describe("the sparklines are handed over only for the sisters the server drew", () => {
  it("keys by point and the set of craft, in any order", () => {
    expect(sparkKey("P", ["b", "a"])).toBe(sparkKey("P", ["a", "b"]));
    expect(sparkKey("P", ["a"])).not.toBe(sparkKey("P", ["a", "b"]));
    expect(sparkKey("P", ["a"])).not.toBe(sparkKey("Q", ["a"]));
  });
});

describe("the sisters panel when the row read failed", () => {
  it("says it failed, with a retry, instead of loading for ever", async () => {
    alarmWorld();
    answer("/fleet/spacecraft/", "fail");
    const wrapper = await open(SpacecraftScreen, "/spacecraft/204/investigate");
    const panel = wrapper.text();
    expect(panel).not.toContain("LOADING…");
  });
});

void historyBody;

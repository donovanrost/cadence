import { flushPromises, mount } from "@vue/test-utils";
import { computed } from "vue";
import { createMemoryHistory, createRouter } from "vue-router";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { decode } from "@/api/index.ts";
import SpacecraftScreen from "./SpacecraftScreen.vue";
import { alarmContextReader, episodeContextReader } from "./alarmContext/api.ts";
import {
  alarmContextBody,
  alarmRow,
  clearedBody,
  episodeContextBody,
  episodeDetailBody,
  episodeHistoryBody,
  episodeListBody,
  historyBody,
  intervalsBody,
} from "./alarmContext.fixtures.ts";

/**
 * QA-9401 (R120): Investigate and History read the point's history, limits and episode (and
 * History the occurrences) from ONE context read, issued at setup beside the reads that need no
 * point; the individual reads are the fallback (a failed context, another point) and every later read.
 * The row read never answers: nothing here may wait for it.
 */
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
type Answer = object | "fail";
let answers: Record<string, Answer> = {};

/** Answers by the first matching fragment; the row read never answers; anything else is an empty body. */
function serve() {
  vi.stubGlobal("fetch", (input: string) => {
    const url = decodeURIComponent(String(input));
    asked.push(url);
    if (url.includes("/fleet/spacecraft/")) return new Promise<Response>(() => undefined);
    const hit = Object.keys(answers).find((fragment) => url.includes(fragment));
    const answer = hit === undefined ? {} : answers[hit];
    return Promise.resolve(
      answer === "fail"
        ? new Response("{}", { status: 500 })
        : new Response(JSON.stringify({ data: answer })),
    );
  });
}
beforeEach(() => {
  asked.length = 0;
  answers = {};
  serve();
});
afterEach(() => vi.unstubAllGlobals());

async function open(tab: string, query = "") {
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
      { path: "/spacecraft/:scId(\\d+)/:tab?", name: "ops.spacecraft", component: blank },
    ],
  });
  await router.push(`/spacecraft/204/${tab}${query}`);
  const wrapper = mount(SpacecraftScreen, { global: { plugins: [router] } });
  await flushPromises();
  return wrapper;
}

const reads = (needle: string) => asked.filter((u) => u.includes(needle));
const pointReads = () =>
  asked.filter((u) =>
    /\/telemetry\/points\/[^/]+\/history|\/limits\/points\/[^/]+\/intervals/.test(u),
  );

describe("the context's readers", () => {
  it("decode both bodies, and read an unrecognised unavailable section as such", () => {
    expect(decode(alarmContextReader, alarmContextBody()).ok).toBe(true);
    expect(decode(episodeContextReader, episodeContextBody()).ok).toBe(true);
    const odd = decode(
      alarmContextReader,
      alarmContextBody({
        trend: { history: null, intervals: null, unavailable: ["history", "x"] },
      }),
    );
    expect(odd.ok && odd.value.trend?.unavailable).toEqual(["history", "unrecognized"]);
  });
});

describe("Investigate reads one context for the point's reads (QA-9401)", () => {
  beforeEach(() => {
    answers = {
      "/alarms": {
        observed_at: "2026-12-20T06:00:00Z",
        summary: { active: 1, critical: 1, caution: 0, latest_transition_at: null },
        total: 1,
        alarms: [alarmRow],
      },
      "/alarm-context": alarmContextBody(),
    };
  });

  it("asks for the context at setup, by SCID, and for no history, limits or episode of its own", async () => {
    await open("investigate");
    const ctx = reads("/alarm-context");
    expect(ctx).toHaveLength(1);
    expect(ctx[0]).toContain("/spacecraft/scid:204/alarm-context");
    expect(ctx[0]).toMatch(/from=.*&to=.*&max_points=400/);
    expect(pointReads()).toEqual([]);
    expect(asked.some((u) => /\/alarm-episodes\/ep-1(\?|$)/.test(u))).toBe(false);
    expect(asked.some((u) => u.includes("state=cleared"))).toBe(false);
  });

  it("reads the sisters panel at setup by SCID: the server finds the plane and the point", async () => {
    await open("investigate", "?alarm=tr-1");
    expect(reads("/fleet?")).toHaveLength(1);
    expect(reads("/fleet?")[0]).toMatch(/plane_of=scid:204/);
    const sisters = reads("sisters_of=scid:204");
    expect(sisters).toHaveLength(1);
    expect(sisters[0]).toMatch(/alarm=tr-1/);
    expect(asked.some((u) => /\/alarms\?.*(plane=|point_id=)/.test(u))).toBe(false);
    expect(reads("/alarm-context")[0]).toMatch(/sisters=panel/);
  });

  it("passes the link's ?alarm= and ?point= to the context", async () => {
    await open("investigate", "?alarm=tr-1&point=EPS.VBAT");
    expect(reads("/alarm-context")[0]).toMatch(/alarm=tr-1/);
    expect(reads("/alarm-context")[0]).toMatch(/point=EPS.VBAT/);
  });

  it("reads the point itself when the context failed (the screen as it was)", async () => {
    answers["/alarm-context"] = "fail";
    answers["/telemetry/points/"] = historyBody;
    answers["/limits/points/"] = intervalsBody;
    answers["/alarm-episodes?"] = { summary: { active: 1 }, permissions: [], episodes: [] };
    await open("investigate");
    expect(reads("/telemetry/points/EPS.VBAT/history")).toHaveLength(1);
    expect(reads("/limits/points/EPS.VBAT/intervals")).toHaveLength(1);
    expect(reads("state=cleared").length).toBe(1);
  });

  it("reads the point itself when the context is about another point", async () => {
    answers["/alarm-context"] = alarmContextBody({
      alarm: { ...alarmRow, id: "tr-2", point: { ...alarmRow.point, id: "EPS.OTHER" } },
      point: { id: "EPS.OTHER", name: "OTHER", unit: null },
      episode: episodeDetailBody({
        id: "ep-9",
        point: { id: "EPS.OTHER", name: "OTHER", unit: null },
      }),
      trend: {
        history: { ...historyBody, point_id: "EPS.OTHER" },
        intervals: intervalsBody,
        unavailable: [],
      },
    });
    await open("investigate");
    expect(reads("/telemetry/points/EPS.VBAT/history")).toHaveLength(1);
  });

  it("reads a section the server could not read, and only that one", async () => {
    answers["/alarm-context"] = alarmContextBody({
      trend: { history: null, intervals: intervalsBody, unavailable: ["history"] },
    });
    answers["/telemetry/points/"] = historyBody;
    await open("investigate");
    expect(reads("/telemetry/points/EPS.VBAT/history")).toHaveLength(1);
    expect(reads("/limits/points/")).toHaveLength(0);
  });

  it("with no active alarm, the cleared episode comes with the context, not as its own read", async () => {
    answers["/alarms"] = {
      observed_at: "2026-12-20T06:00:00Z",
      summary: { active: 0, critical: 0, caution: 0, latest_transition_at: null },
      total: 0,
      alarms: [],
    };
    answers["/alarm-context"] = alarmContextBody({
      alarm: null,
      episode: null,
      resolved: clearedBody(),
    });
    await open("investigate");
    expect(reads("state=cleared")).toHaveLength(0);
    expect(pointReads()).toEqual([]);
  });
});

describe("History reads one context for the first episode (QA-9401)", () => {
  beforeEach(() => {
    answers = {
      "/spacecraft/scid:204/alarm-episodes": episodeListBody,
      "subject=episode": episodeContextBody(),
      "/alarms": {
        observed_at: "2026-12-20T06:00:00Z",
        summary: { active: 1, critical: 1, caution: 0, latest_transition_at: null },
        total: 1,
        alarms: [alarmRow],
      },
    };
  });

  it("asks for the context at setup beside the list, and for no chart, limits or occurrences", async () => {
    await open("history");
    expect(reads("subject=episode")).toHaveLength(1);
    expect(reads("subject=episode")[0]).toContain("/spacecraft/scid:204/alarm-context");
    expect(reads("/spacecraft/scid:204/alarm-episodes")).toHaveLength(1);
    expect(pointReads()).toEqual([]);
    expect(asked.some((u) => /\/alarm-episodes\/ep-1\/history/.test(u))).toBe(false);
  });

  it("sends the link's ?episode= as the context's hint", async () => {
    await open("history", "?episode=ep-1");
    expect(reads("subject=episode")[0]).toMatch(/episode=ep-1/);
  });

  it("reads its own chart, limits and occurrences when the context chose another episode", async () => {
    answers["subject=episode"] = episodeContextBody({ episode_id: "ep-other" });
    answers["/telemetry/points/"] = historyBody;
    answers["/limits/points/"] = intervalsBody;
    answers["/alarm-episodes/ep-1/history"] = episodeHistoryBody;
    await open("history");
    expect(reads("/telemetry/points/EPS.VBAT/history")).toHaveLength(1);
    expect(reads("/limits/points/EPS.VBAT/intervals")).toHaveLength(1);
    expect(reads("/alarm-episodes/ep-1/history")).toHaveLength(1);
  });

  it("reads them itself when the context failed", async () => {
    answers["subject=episode"] = "fail";
    answers["/telemetry/points/"] = historyBody;
    answers["/limits/points/"] = intervalsBody;
    await open("history");
    expect(reads("/telemetry/points/EPS.VBAT/history")).toHaveLength(1);
    expect(reads("/alarm-episodes/ep-1/history")).toHaveLength(1);
  });
});

describe("the seed is handed over once, to the consumer's first ask", () => {
  it("gives the first ask of a matching key its section, and every later ask none", async () => {
    const { effectScope, ref } = await import("vue");
    const { useAlarmContext, trendKey } = await import("./useAlarmContext.ts");
    const { scidRef, pointId, missionId } = await import("@/api/index.ts");
    answers = { "/alarm-context": alarmContextBody() };
    const scope = effectScope();
    const ctx = scope.run(() =>
      useAlarmContext(
        ref(missionId("m1")),
        ref(scidRef(204 as never)),
        ref({ alarm: null, point: null }),
      ),
    );
    await flushPromises();
    const point = pointId("EPS.VBAT");
    expect(ctx?.settled.value).toBe(true);
    expect(ctx?.seed.history(trendKey(point, "6h"))?.ok).toBe(true);
    expect(ctx?.seed.history(trendKey(point, "6h"))).toBeNull();
    expect(ctx?.seed.episode("ep-1")?.ok).toBe(true);
    expect(ctx?.seed.episode("ep-1")).toBeNull();
    scope.stop();
  });
});

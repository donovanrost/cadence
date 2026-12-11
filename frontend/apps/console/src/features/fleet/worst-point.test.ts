import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { createMemoryHistory, createRouter } from "vue-router";
import { decode, pointId } from "@/api/index.ts";
import { heroStatus } from "@/features/investigate/model.ts";
import { deriveQueue } from "@/features/now/queue.ts";
import { search } from "@/features/palette/results.ts";
import { fleetReader, type FleetWorstPoint } from "./api.ts";
import { fleetOf, spacecraftRow } from "./fixtures.test-support.ts";
import FleetMatrix from "./FleetMatrix.vue";
import FleetTable from "./FleetTable.vue";
import { worstPointWhen } from "./worstPoint.ts";

const live$ = vi.hoisted(() => ({ connection: "live" }));
vi.mock("@/live/index.ts", async (original) => {
  const { computed } = await import("vue");
  return {
    ...(await original<typeof import("@/live/index.ts")>()),
    useConnection: () => computed(() => live$.connection),
  };
});
afterEach(() => {
  live$.connection = "live";
});

/**
 * #927 (#926): every place a craft's worst point shows says whether it's a live alarm or a
 * ground-limit result checked some time ago, never implying live for a ground limit.
 */
const AT = Date.parse("2026-11-08T02:41:17Z");
const live: FleetWorstPoint = {
  point_id: pointId("EPS.VBAT"),
  point_name: "VBAT",
  value: null,
  limit_state: "critical",
  raw_limit_state: null,
  received_at: null,
  source: "catalog_monitoring",
  evaluated_at: null,
};
const ground = (evaluated_at: string | null): FleetWorstPoint => ({
  point_id: pointId("THERM.T1"),
  point_name: "T1",
  value: 41.5,
  limit_state: "caution",
  raw_limit_state: "yellow_high",
  received_at: "2026-11-08T02:39:00Z",
  source: "ground_limit",
  evaluated_at,
});
const rows = (evaluatedAt: string | null) => [
  spacecraftRow(1, {
    state: "critical",
    limit_state: "critical",
    violating_points: 1,
    worst_point: live,
  }),
  spacecraftRow(2, {
    state: "caution",
    limit_state: "caution",
    violating_points: 1,
    worst_point: ground(evaluatedAt),
  }),
];

describe("the worst point's source (#927)", () => {
  it("says Live alarm, or Checked N ago, and claims neither for a ground limit with no time", () => {
    expect(worstPointWhen(live, AT)).toBe("Live alarm");
    expect(worstPointWhen(ground("2026-11-08T02:38:05Z"), AT)).toBe("Checked 3m 12s ago");
    expect(worstPointWhen(ground(null), AT)).toBe("Check time not reported");
  });

  it("decodes a source this console doesn't know, and then claims nothing", () => {
    const fleet = fleetOf([
      spacecraftRow(1, { state: "critical", worst_point: { ...live, source: "unrecognized" } }),
    ]);
    const raw = JSON.parse(JSON.stringify(fleet)) as {
      spacecraft: { worst_point: { source: string } }[];
    };
    const first = raw.spacecraft[0];
    if (first) first.worst_point.source = "satellite_gossip";
    const r = decode(fleetReader, raw);
    if (!r.ok) throw new Error(r.error.message);
    const point = r.value.spacecraft[0]?.worst_point;
    if (!point) throw new Error("no point");
    expect(point.source).toBe("unrecognized");
    expect(worstPointWhen(point, AT)).toBeNull();
  });
});

describe("where the worst point shows (#927)", () => {
  it("Now: the row's evidence says Live alarm, or when it was checked, from the read's own time", () => {
    const items = deriveQueue(fleetOf(rows("2026-11-08T02:40:00Z")));
    const sentences = items.map((i) => i.sentence);
    expect(sentences).toContain("VBAT is out of limits · Live alarm.");
    expect(sentences).toContain("T1 reads 41.5 · Checked 1m 17s ago.");
  });

  it("Investigate: the hero status says it", () => {
    const [crit, caution] = rows("2026-11-08T02:40:00Z");
    if (!crit || !caution) throw new Error("rows");
    expect(heroStatus(crit, null, AT).label).toBe("Critical · VBAT · Live alarm");
    expect(heroStatus(caution, null, AT).label).toBe("Caution · T1 · Checked 1m 17s ago");
  });

  it("the palette: a spacecraft result's subtitle says it", () => {
    const results = search("EARENDIL", rows("2026-11-08T02:40:00Z"), [], false, AT);
    const subtitles = results.map((r) => r.subtitle ?? "");
    expect(subtitles.some((s) => s.startsWith("Critical · VBAT · Live alarm"))).toBe(true);
    expect(subtitles.some((s) => s.startsWith("Caution · T1 · Checked 1m 17s ago"))).toBe(true);
  });

  const router = () =>
    createRouter({
      history: createMemoryHistory(),
      routes: [
        { path: "/", component: { template: "<div />" } },
        { path: "/fleet/:scId/:tab?", name: "ops.spacecraft", component: { template: "<div />" } },
        { path: "/fleet", name: "ops.fleet", component: { template: "<div />" } },
      ],
    });

  it("the Fleet table: the state cell says it", async () => {
    const checked = new Date(Date.now() - 3 * 60_000).toISOString();
    const w = mount(FleetTable, {
      props: { rows: rows(checked), total: 2 },
      global: { plugins: [router()] },
    });
    await flushPromises();
    expect(w.text()).toContain("VBAT · Live alarm");
    expect(w.text()).toMatch(/T1 · Checked \d+m( \d+s)? ago/);
    w.unmount();
  });

  it("disconnected, a live alarm still names its source, never claims to be live now (rule 4)", async () => {
    live$.connection = "offline";
    const checked = new Date(Date.now() - 3 * 60_000).toISOString();
    const w = mount(FleetTable, {
      props: { rows: rows(checked), total: 2 },
      global: { plugins: [router()] },
    });
    await flushPromises();
    expect(w.text()).toContain("VBAT · Live alarm");
    expect(w.text()).not.toMatch(/Live(?! alarm)/);
    const [crit] = rows(checked);
    if (!crit) throw new Error("rows");
    expect(heroStatus(crit, null, AT).label).not.toMatch(/Live(?! alarm)/);
    expect(
      deriveQueue(fleetOf(rows(checked)))
        .map((i) => i.sentence)
        .join(" "),
    ).not.toMatch(/Live(?! alarm)/);
    w.unmount();
  });

  it("the matrix: the inspector says it (no room in the cells)", async () => {
    const checked = new Date(Date.now() - 3 * 60_000).toISOString();
    const [crit, caution] = rows(checked);
    if (!crit || !caution) throw new Error("rows");
    const w = mount(FleetMatrix, {
      props: { spacecraft: [crit, caution], selectedPlane: null },
      global: { plugins: [router()] },
      attachTo: document.body,
    });
    await flushPromises();
    await w.find(`[data-sc="${crit.id}"]`).trigger("mouseover");
    expect(w.text()).toContain("VBAT · Live alarm");
    await w.find(`[data-sc="${caution.id}"]`).trigger("mouseover");
    expect(w.text()).toMatch(/T1 · Checked \d+m( \d+s)? ago/);
    w.unmount();
  });
});

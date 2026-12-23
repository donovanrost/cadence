import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId, scid, spacecraftId } from "@/api/index.ts";
import {
  fetchFleetLayout,
  fetchFleetPage,
  fetchFleetSpacecraft,
  fetchTargetIds,
  type FleetQuery,
} from "./api.ts";
import { fakeServer, layoutOf, pageBody, spacecraftRow } from "./fixtures.test-support.ts";

const m = missionId("m-1");
afterEach(() => vi.unstubAllGlobals());

describe("GET /fleet (a worst-first page)", () => {
  it("sends the screen's filters to the server and decodes the page, its count and its cursor", async () => {
    const rows = [spacecraftRow(1), spacecraftRow(2)];
    const { asked, stub } = fakeServer({
      "/fleet": { data: pageBody(rows, 312), meta: { next_cursor: "c2" } },
    });
    vi.stubGlobal("fetch", stub);
    const query: FleetQuery = {
      states: ["critical", "stale"],
      plane: 3,
      profile: "p1",
      q: "31",
      contact: true,
    };
    const r = await fetchFleetPage(m, query, { limit: 50, cursor: "c1" });
    const url = asked[0];
    expect(Object.fromEntries(url?.searchParams ?? [])).toEqual({
      limit: "50",
      cursor: "c1",
      state: "critical,stale",
      plane: "3",
      profile: "p1",
      q: "31",
      contact: "1",
    });
    if (!r.ok) throw new Error("read failed");
    expect(r.value.spacecraft).toHaveLength(2);
    expect([r.value.matched, r.value.nextCursor]).toEqual([312, "c2"]);
  });

  it("sends nothing for an empty filter, and asks 50 by default", async () => {
    const { asked, stub } = fakeServer({
      "/fleet": { data: pageBody([spacecraftRow(1)]), meta: { next_cursor: null } },
    });
    vi.stubGlobal("fetch", stub);
    await fetchFleetPage(m, { states: [], plane: null, profile: null, q: "" });
    expect(asked[0]?.search).toBe("?limit=50");
  });

  it("is malformed when the counts do not add up to the total", async () => {
    const body = pageBody([spacecraftRow(1)]);
    const { stub } = fakeServer({
      "/fleet": {
        data: { ...body, counts: { ...body.counts, nominal: 0 } },
        meta: { next_cursor: null },
      },
    });
    vi.stubGlobal("fetch", stub);
    const r = await fetchFleetPage(m, {});
    expect(!r.ok && r.error.kind).toBe("malformed");
  });

  it("is malformed for a state this console does not know", async () => {
    const body = pageBody([{ ...spacecraftRow(1), state: "green" as never }]);
    const { stub } = fakeServer({ "/fleet": { data: body, meta: { next_cursor: null } } });
    vi.stubGlobal("fetch", stub);
    const r = await fetchFleetPage(m, {});
    expect(r.ok).toBe(false);
  });
});

describe("GET /fleet/layout, /fleet/spacecraft/:ref and /fleet/ids", () => {
  it("decodes the compact rows of the whole fleet", async () => {
    const rows = [spacecraftRow(1), spacecraftRow(2, { in_contact: true })];
    const { stub } = fakeServer({
      "/fleet/layout": { data: { observed_at: "2026-11-08T02:41:17Z", rows: rows.map(layoutOf) } },
    });
    vi.stubGlobal("fetch", stub);
    const r = await fetchFleetLayout(m);
    expect(r.ok && r.value.rows.map((row) => row.in_contact)).toEqual([null, true]);
  });

  it("rejects a layout row without its SCID", async () => {
    const row = { ...layoutOf(spacecraftRow(1)), scid: "x" };
    const { stub } = fakeServer({
      "/fleet/layout": { data: { observed_at: "2026-11-08T02:41:17Z", rows: [row] } },
    });
    vi.stubGlobal("fetch", stub);
    expect((await fetchFleetLayout(m)).ok).toBe(false);
  });

  it("reads one spacecraft by SCID with its neighbours, in one request", async () => {
    const sc = spacecraftRow(312);
    const next = { id: spacecraftId("sc-313"), scid: scid(313), name: "EARENDIL-313" };
    const { asked, stub } = fakeServer({
      "/fleet/spacecraft/scid%3A312": { data: { spacecraft: sc, prev: null, next } },
    });
    vi.stubGlobal("fetch", stub);
    const r = await fetchFleetSpacecraft(m, "scid:312");
    expect(asked).toHaveLength(1);
    expect(r.ok && [r.value.spacecraft.scid, r.value.prev, r.value.next?.scid]).toEqual([
      312,
      null,
      313,
    ]);
  });

  it("asks for the ids a filter keeps, without a limit or cursor", async () => {
    const { asked, stub } = fakeServer({
      "/fleet/ids": { data: { ids: ["sc-1", "sc-2"], truncated: false } },
    });
    vi.stubGlobal("fetch", stub);
    const r = await fetchTargetIds(m, { plane: 3, states: ["caution"] });
    expect(asked[0]?.search).toBe("?state=caution&plane=3");
    expect(r.ok && r.value.ids).toEqual(["sc-1", "sc-2"]);
  });
});

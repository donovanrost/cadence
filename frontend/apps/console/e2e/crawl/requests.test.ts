import { describe, expect, it } from "vite-plus/test";
import type { ApiEntry } from "./marks.ts";
import {
  distinctSpacecraft,
  fleetReadsOf,
  fanoutOf,
  summarise,
  traceIdOf,
  wallMsOf,
  type FleetIdentity,
  type Headers,
} from "./requests.ts";

const fleet: FleetIdentity = {
  ids: new Set(
    Array.from({ length: 12 }, (_, i) => `spacecraft-earendil-${String(i + 1).padStart(3, "0")}`),
  ),
  scids: new Set(Array.from({ length: 12 }, (_, i) => String(i + 1))),
};

const entry = (
  name: string,
  start: number,
  end: number,
  over: Partial<ApiEntry> = {},
): ApiEntry => ({
  name,
  occurrence: 0,
  start,
  responseStart: start + (end - start) * 0.9,
  responseEnd: end,
  wireBytes: 1000,
  decodedBytes: 5000,
  status: 200,
  ...over,
});

const noAssets = { count: 0, wireBytes: 0 };

describe("summarise", () => {
  it("counts a chain of three serial reads and reports its depth", () => {
    const entries = [
      entry("/api/v1/session", 0, 50),
      entry("/api/v1/missions/m1/config", 60, 120),
      entry("/api/v1/missions/m1/passes", 130, 200),
    ];
    const s = summarise(entries, { byName: new Map() }, 250, 1, noAssets, fleet);
    expect(s.count).toBe(3);
    expect(s.serialDepth).toBe(3);
    expect(s.chain).toHaveLength(3);
    expect(s.wireBytes).toBe(3000);
    expect(s.decodedBytes).toBe(15000);
    expect(s.joins).toBe(1);
  });

  it("names the slowest request with its request id, trace id and db header from the headers", () => {
    const entries = [entry("/api/v1/a", 0, 30), entry("/api/v1/b", 0, 120)];
    const head: Headers = {
      requestId: "Freq",
      traceparent: "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01",
      db: "queries=7; db_ms=12.3; wall_ms=41.0",
    };
    const s = summarise(
      entries,
      { byName: new Map([["/api/v1/b", [head]]]) },
      200,
      0,
      noAssets,
      fleet,
    );
    expect(s.slowest).toMatchObject({
      endpoint: "/b",
      requestId: "Freq",
      traceId: "0af7651916cd43dd8448eb211c80319c",
      db: "queries=7; db_ms=12.3; wall_ms=41.0",
    });
    expect(s.slowest?.ms).toBeCloseTo(120);
  });

  it("leaves the trace id null when no traceparent was sent (Faro off)", () => {
    const head: Headers = { requestId: "Freq", traceparent: null, db: null };
    const s = summarise(
      [entry("/api/v1/a", 0, 30)],
      { byName: new Map([["/api/v1/a", [head]]]) },
      100,
      0,
      noAssets,
      fleet,
    );
    expect(s.slowest?.traceId).toBeNull();
    expect(s.slowest?.requestId).toBe("Freq");
  });

  it("sums the server time along the chain from wall_ms, else the time to first byte", () => {
    const entries = [entry("/api/v1/a", 0, 100), entry("/api/v1/b", 110, 300)];
    const heads = new Map<string, Headers[]>([
      ["/api/v1/a", [{ requestId: null, traceparent: null, db: "wall_ms=40.0" }]],
    ]);
    const s = summarise(entries, { byName: heads }, 400, 0, noAssets, fleet);
    expect(s.serverChainMs).toBeCloseTo(40 + 190 * 0.9, 0);
  });

  it("joins the second request of the same URL to the second response seen", () => {
    const entries = [entry("/api/v1/a", 0, 10), entry("/api/v1/a", 20, 60, { occurrence: 1 })];
    const heads = new Map<string, Headers[]>([
      [
        "/api/v1/a",
        [
          { requestId: "first", traceparent: null, db: null },
          { requestId: "second", traceparent: null, db: null },
        ],
      ],
    ]);
    expect(summarise(entries, { byName: heads }, 100, 0, noAssets, fleet).slowest?.requestId).toBe(
      "second",
    );
  });
});

describe("fan-out signals", () => {
  it("signal 1: one endpoint read with 5 or more different URLs", () => {
    const entries = Array.from({ length: 10 }, (_, i) =>
      entry(`/api/v1/spacecraft/id-${i}/state`, 0, 20),
    );
    const s = summarise(entries, { byName: new Map() }, 100, 0, noAssets, fleet);
    expect(s.repeated).toEqual([{ endpoint: "GET /spacecraft/:id/state", count: 10 }]);
    expect(fanoutOf(s)).toEqual(["GET /spacecraft/:id/state x10"]);
  });

  it("signal 2: spacecraft named in query values, which differ in the query rather than the path", () => {
    const urls = Array.from(
      { length: 6 },
      (_, i) => `/api/v1/passes?spacecraft=spacecraft-earendil-${String(i + 1).padStart(3, "0")}`,
    );
    expect(distinctSpacecraft(urls, fleet)).toBe(6);
    const s = summarise(
      urls.map((u) => entry(u, 0, 20)),
      { byName: new Map() },
      100,
      0,
      noAssets,
      fleet,
    );
    expect(fanoutOf(s)).toEqual(["GET /passes x6", "6 distinct spacecraft in request URLs"]);
  });

  it("reads a SCID only after a word that says it is one: limit=3 is not spacecraft 3", () => {
    expect(distinctSpacecraft(["/api/v1/passes?limit=3&page=4"], fleet)).toBe(0);
    expect(distinctSpacecraft(["/api/v1/fleet/3", "/api/v1/passes?scid=4,5"], fleet)).toBe(3);
  });

  it("is quiet for a screen that names one spacecraft", () => {
    const s = summarise(
      [entry("/api/v1/fleet/3", 0, 10), entry("/api/v1/spacecraft/spacecraft-earendil-003", 0, 10)],
      { byName: new Map() },
      50,
      0,
      noAssets,
      fleet,
    );
    expect(fanoutOf(s)).toEqual([]);
  });
});

describe("header readers", () => {
  it("reads wall_ms and the W3C trace id", () => {
    expect(wallMsOf("queries=2; db_ms=1.0; wall_ms=12.5; rows=3")).toBe(12.5);
    expect(wallMsOf(null)).toBeNull();
    expect(traceIdOf("00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01")).toBe(
      "0af7651916cd43dd8448eb211c80319c",
    );
    expect(traceIdOf("garbage")).toBeNull();
  });
});

describe("fleetReadsOf", () => {
  const at = (rest: string) => `/api/v1/missions/mission-1/fleet${rest}`;

  it("reports the whole-fleet page, the layout and unbounded pages", () => {
    expect(fleetReadsOf([at(""), at("?limit=50"), at("/layout"), at("?state=degraded")])).toEqual([
      "/fleet",
      "/fleet?limit=50",
      "/fleet/layout",
      "/fleet?state=degraded",
    ]);
  });

  it("allows ids, plane, limit=1, the one-row read and the id list (DEC-R50c-1)", () => {
    expect(
      fleetReadsOf([
        at("?ids=a,b"),
        at("?plane=2&limit=200"),
        at("?limit=200&plane_of=scid%3A1"),
        at("?limit=1"),
        at("/spacecraft/scid:12"),
        at("/ids?state=degraded"),
      ]),
    ).toEqual([]);
  });

  it("ignores other endpoints, `limit=10` is not `limit=1`", () => {
    expect(
      fleetReadsOf(["/api/v1/missions/m/spacecraft/names?q=a", "/api/v1/missions/m/passes"]),
    ).toEqual([]);
    expect(fleetReadsOf([at("?limit=10")])).toEqual(["/fleet?limit=10"]);
  });
});

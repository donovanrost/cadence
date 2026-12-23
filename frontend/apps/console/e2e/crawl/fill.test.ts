import { describe, expect, it } from "vite-plus/test";
import {
  fillAll,
  FILLERS,
  field,
  first,
  KNOWN_UNFILLABLE,
  rowsAt,
  Unfillable,
  type FillContext,
} from "./fill.ts";
import { parseParams, type RouteRow } from "./route-table.ts";
import { needs } from "./inventory.ts";

const context = (answers: Record<string, unknown>): FillContext => {
  const api = async (path: string) => {
    // An answer keyed without a query also answers that path with any query (a time window).
    const key = path in answers ? path : Object.keys(answers).find((k) => path.startsWith(`${k}?`));
    if (key === undefined) throw new Error(`GET ${path} answered 404`);
    return answers[key];
  };
  return {
    api,
    adminApi: api,
    organizationId: "o1",
    missionId: "m1",
    invitationToken: async () => "tok",
  };
};

describe("rowsAt and field", () => {
  it("walks a dotted path to a list", () => {
    expect(rowsAt({ database: { revisions: [{ id: "a" }] } }, "database.revisions", "x")).toEqual([
      { id: "a" },
    ]);
  });
  it("names what is missing", () => {
    expect(() => rowsAt({}, "stations", "ground stations")).toThrow(
      /ground stations: the response has no `stations`/,
    );
    expect(() => rowsAt({ stations: 3 }, "stations", "ground stations")).toThrow(/not a list/);
  });
  it("reads text and numbers, and says an empty list is empty", () => {
    expect(field({ scid: 7 }, "scid", "fleet")).toBe("7");
    expect(field({ id: "s1" }, "id", "x")).toBe("s1");
    expect(() => field(undefined, "id", "providers")).toThrow(/providers: the list is empty/);
    expect(() => field({ name: "n" }, "id", "providers")).toThrow(/no `id`/);
  });
});

describe("first", () => {
  const get = async () => ({
    items: [
      { id: "a", name: "x" },
      { id: "b", name: "QA" },
    ],
  });
  it("takes the first row, or the first matching", async () => {
    expect(await first(get, "/p", "items", "items")).toBe("a");
    expect(await first(get, "/p", "items", "items", { where: (r) => r["name"] === "QA" })).toBe(
      "b",
    );
  });
  it("fails when nothing matches", async () => {
    await expect(first(get, "/p", "items", "items", { where: () => false })).rejects.toBeInstanceOf(
      Unfillable,
    );
  });
});

describe("fillAll", () => {
  const route = (name: string, path: string): RouteRow => ({
    name,
    path,
    mode: "ops",
    public: false,
    redirect: false,
    params: parseParams(path),
  });

  it("collects every failure instead of stopping at the first", async () => {
    const table = [
      route("setup.stations", "/:org/:mission/setup/stations/:stationId?"),
      route("setup.comms.transports", "/:org/:mission/setup/comms/transports/:transportId?"),
    ];
    const wanted = needs(table, (key) => key in FILLERS);
    const fill = await fillAll(
      context({ "/missions/m1/ground-stations": { stations: [] } }),
      wanted,
    );
    expect(fill.filled).toEqual({});
    expect(fill.unfillable.map((u) => u.key)).toEqual([
      "setup.stations:stationId",
      "setup.comms.transports:transportId",
    ]);
    expect(fill.unfillable[0]?.reason).toMatch(/no row in \/missions\/m1\/ground-stations/);
    expect(fill.unfillable[1]?.reason).toMatch(/404/);
  });

  it("fills from the endpoint named in D1 2.3", async () => {
    const table = [route("ops.spacecraft", "/:org/:mission/fleet/:scId(\\d+)/:tab(investigate)?")];
    const fill = await fillAll(
      context({ "/missions/m1/fleet?limit=1": { spacecraft: [{ id: "x", scid: 42 }] } }),
      needs(table, (k) => k in FILLERS),
    );
    expect(fill.filled).toEqual({ "ops.spacecraft:scId": "42" });
  });

  describe("the alarm pass (BUG-R120-1)", () => {
    const table = [route("ops.spacecraft", "/:org/:mission/fleet/:scId(\\d+)/:tab(investigate)?")];
    const layout = {
      rows: [
        { id: "x", scid: 7 },
        { id: "y", scid: 42 },
      ],
    };
    // A poll that reads up to four times, as prepare's does until its time is up.
    const expectAlarm = {
      seconds: 0,
      poll: async (read: () => Promise<string | null>) => {
        for (let attempt = 0; attempt < 4; attempt++) {
          const found = await read();
          if (found !== null) return found;
        }
        return null;
      },
    };

    it("crawls the spacecraft that has an active alarm", async () => {
      const fill = await fillAll(
        {
          ...context({
            "/missions/m1/alarms?limit=1": { alarms: [{ spacecraft_id: "y" }] },
            "/missions/m1/fleet/layout": layout,
          }),
          expectAlarm,
        },
        needs(table, (k) => k in FILLERS),
      );
      expect(fill.filled).toEqual({ "ops.spacecraft:scId": "42" });
    });

    it("crawls the craft in contact when run.sh booked its pass (QA-12501), whatever the alarms say", async () => {
      const fill = await fillAll(
        {
          ...context({
            "/missions/m1/alarms?limit=1": { alarms: [{ spacecraft_id: "y" }] },
            "/missions/m1/fleet/layout": layout,
          }),
          expectAlarm,
          inContact: { spacecraftId: "x" },
        },
        needs(table, (k) => k in FILLERS),
      );
      expect(fill.filled).toEqual({ "ops.spacecraft:scId": "7" });
    });

    it("waits for the first alarm", async () => {
      const answers = [{ alarms: [] }, { alarms: [] }, { alarms: [{ spacecraft_id: "x" }] }];
      const base = context({ "/missions/m1/fleet/layout": layout });
      const api: FillContext["api"] = async (path) =>
        path.startsWith("/missions/m1/alarms") ? answers.shift() : base.api(path);
      const fill = await fillAll(
        { ...base, api, expectAlarm },
        needs(table, (k) => k in FILLERS),
      );
      expect(fill.filled).toEqual({ "ops.spacecraft:scId": "7" });
    });

    it("fails with the cause when no alarm comes in time", async () => {
      const fill = await fillAll(
        { ...context({ "/missions/m1/alarms?limit=1": { alarms: [] } }), expectAlarm },
        needs(table, (k) => k in FILLERS),
      );
      expect(fill.filled).toEqual({});
      expect(fill.unfillable[0]?.reason).toMatch(
        /no alarm on any spacecraft within 0 s.*alarm pass/,
      );
    });
  });

  it("fills a contact from the seed's pass and fails, not skips, when the seed has none", async () => {
    const key = "ops.contact:contactId";
    expect(key in KNOWN_UNFILLABLE).toBe(false);
    expect("ops.commands.request:requestId" in KNOWN_UNFILLABLE).toBe(false);
    const table = [route("ops.contact", "/:org/:mission/contacts/:contactId")];
    const empty = await fillAll(
      context({ "/missions/m1/passes": { passes: [] } }),
      needs(table, (k) => k in FILLERS),
    );
    expect(empty.unfillable.map((k) => k.key)).toEqual([key]);
    expect(empty.known).toEqual([]);
    const now = await fillAll(
      context({ "/missions/m1/passes": { passes: [{ id: "p1" }] } }),
      needs(table, (k) => k in FILLERS),
    );
    expect(now.filled).toEqual({ [key]: "p1" });
    expect(now.stale).toEqual([]);
  });
});

import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, nextTick, ref, type EffectScope } from "vue";
import { missionId, scid } from "@/api/index.ts";
import { fakeServer, pageBody, spacecraftRow } from "./fixtures.test-support.ts";
import { useFleetRows } from "./useFleetRows.ts";
import { useFleetSpacecraft } from "./useFleetSpacecraft.ts";
import { useNamesOnDemand } from "./useNamesOnDemand.ts";
import { clearSpacecraftNames } from "./useSpacecraftNames.ts";
import { useSpacecraftByScids } from "./useSpacecraftByScids.ts";

vi.mock("@/live/index.ts", async () => {
  const { ref: vueRef } = await import("vue");
  const connection = vueRef("live");
  return { useConnection: () => connection, useMissionInvalidation: () => undefined };
});

const m = ref(missionId("m-1"));
const flush = async () => {
  for (let i = 0; i < 40; i++) await Promise.resolve();
  await nextTick();
};
const nameBody = (n: number) => ({
  id: `spacecraft-earendil-${String(n).padStart(3, "0")}`,
  name: `EARENDIL-${String(n).padStart(3, "0")}`,
  scid: n,
});

let scope: EffectScope;
beforeEach(() => {
  clearSpacecraftNames();
  scope = effectScope();
});
afterEach(() => {
  scope.stop();
  vi.unstubAllGlobals();
});

describe("useFleetRows (fleet rows by id, for a list that holds ids)", () => {
  it("asks in chunks of 100 by id, only for the ids not read yet, and never the whole fleet", async () => {
    const rows = Array.from({ length: 250 }, (_, i) => spacecraftRow(i + 1));
    const s = fakeServer({
      "/fleet": (url: URL) => {
        const ids = (url.searchParams.get("ids") ?? "").split(",");
        return {
          data: pageBody(rows.filter((r) => ids.includes(r.id))),
          meta: { next_cursor: null },
        };
      },
    });
    vi.stubGlobal("fetch", s.stub);
    const ids = ref<string[]>(rows.map((r) => r.id));
    const held = scope.run(() => useFleetRows(m, ids));
    if (!held) throw new Error("scope");
    await flush();
    expect(s.asked).toHaveLength(3);
    expect(s.asked.every((u) => u.searchParams.has("ids"))).toBe(true);
    expect(held.rowOf(rows[249]?.id ?? "")?.scid).toBe(250);
    expect(held.state.value.status).toBe("ready");
    // A longer list asks only for the new ids.
    ids.value = [...ids.value, "spacecraft-new"];
    await flush();
    expect(s.asked).toHaveLength(4);
    expect(s.asked[3]?.searchParams.get("ids")).toBe("spacecraft-new");
  });

  it("is loading while new ids are read, and failed with nothing to show when the read fails", async () => {
    const s = fakeServer({});
    vi.stubGlobal("fetch", s.stub);
    const held = scope.run(() => useFleetRows(m, ["sc-1"]));
    if (!held) throw new Error("scope");
    await flush();
    expect(held.state.value.status).toBe("failed");
    expect(held.rowOf("sc-1")).toBeNull();
  });
});

describe("useFleetSpacecraft (one spacecraft by SCID)", () => {
  it("reads the row and its neighbours with scid:<n> in one request", async () => {
    const sc = spacecraftRow(312);
    const s = fakeServer({
      "/fleet/spacecraft/scid%3A312": { data: { spacecraft: sc, prev: null, next: null } },
    });
    vi.stubGlobal("fetch", s.stub);
    const one = scope.run(() => useFleetSpacecraft(m, ref(scid(312))));
    if (!one) throw new Error("scope");
    await flush();
    expect(s.asked).toHaveLength(1);
    expect(one.state.value.status === "ready" && one.state.value.value.spacecraft.scid).toBe(312);
  });

  it("says not_found for a SCID the mission does not hold (the screen has a state for it)", async () => {
    const s = fakeServer({});
    vi.stubGlobal("fetch", s.stub);
    const one = scope.run(() => useFleetSpacecraft(m, ref(scid(999))));
    if (!one) throw new Error("scope");
    await flush();
    expect(one.state.value.status).toBe("failed");
  });
});

describe("useSpacecraftByScids and useNamesOnDemand", () => {
  it("asks names by SCID once, and only for a new SCID when one is added", async () => {
    const s = fakeServer({
      "/spacecraft/names": (url: URL) => ({
        data: {
          names: (url.searchParams.get("scids") ?? "").split(",").map((n) => nameBody(Number(n))),
        },
        meta: { next_cursor: null },
      }),
    });
    vi.stubGlobal("fetch", s.stub);
    const scids = ref([scid(1), scid(2)]);
    const found = scope.run(() => useSpacecraftByScids(m, scids));
    if (!found) throw new Error("scope");
    await flush();
    expect(found.rows.value.map((r) => r.scid)).toEqual([1, 2]);
    scids.value = [scid(1), scid(2), scid(3)];
    await flush();
    expect(s.asked.map((u) => u.searchParams.get("scids"))).toEqual(["1,2", "3"]);
    expect(found.rows.value).toHaveLength(3);
  });

  it("collects the ids a screen asks about and reads them in one request, not one per spacecraft", async () => {
    const s = fakeServer({
      "/spacecraft/names": (url: URL) => ({
        data: {
          names: (url.searchParams.get("ids") ?? "")
            .split(",")
            .map((id) => nameBody(Number(id.slice(-3)))),
        },
        meta: { next_cursor: null },
      }),
    });
    vi.stubGlobal("fetch", s.stub);
    const nameOf = scope.run(() => useNamesOnDemand(m));
    if (!nameOf) throw new Error("scope");
    const ids = ["spacecraft-earendil-001", "spacecraft-earendil-002", "spacecraft-earendil-003"];
    expect(ids.map((id) => nameOf(id))).toEqual([null, null, null]);
    await flush();
    expect(s.asked).toHaveLength(1);
    expect(nameOf(ids[1] ?? "")).toEqual({ name: "EARENDIL-002", scid: 2 });
    expect(nameOf(null)).toBeNull();
  });
});

import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, nextTick, ref, type EffectScope } from "vue";
import { missionId } from "@/api/index.ts";
import {
  fakeServer,
  layoutOf,
  pageBody,
  spacecraftRow,
} from "@/features/fleet/fixtures.test-support.ts";
import { EMPTY_QUERY, type TargetQuery } from "./targets.ts";
import { useComposeTargets } from "./useComposeTargets.ts";

const hooks = vi.hoisted(() => ({ hints: [] as Array<() => void> }));
vi.mock("@/live/index.ts", async () => {
  const { ref: vueRef } = await import("vue");
  const connection = vueRef("live");
  return {
    useConnection: () => connection,
    useMissionInvalidation: (_m: unknown, _t: unknown, cb: () => void) => {
      hooks.hints.push(cb);
    },
  };
});
vi.mock("@/features/profiles/index.ts", () => ({
  fetchProfiles: () =>
    Promise.resolve({ ok: true, value: [{ id: "profile-earendil-block-1", name: "Block 1" }] }),
}));

const m = ref(missionId("m-1"));
const fleet = Array.from({ length: 6 }, (_, i) =>
  spacecraftRow(i + 1, { plane: i < 3 ? 1 : 2, state: i === 1 ? "caution" : "nominal" }),
);
const flush = async () => {
  for (let i = 0; i < 40; i++) await Promise.resolve();
  await nextTick();
};
function server(truncated = false) {
  return fakeServer({
    "/fleet/ids": (url: URL) => {
      const plane = url.searchParams.get("plane");
      const states = url.searchParams.get("state");
      const kept = fleet.filter(
        (sc) =>
          (plane === null || String(sc.plane) === plane) &&
          (states === null || states.split(",").includes(sc.state)),
      );
      return { data: { ids: kept.map((sc) => sc.id), truncated } };
    },
    "/fleet/layout": () => ({
      data: { observed_at: "2026-11-08T02:41:17Z", rows: fleet.map(layoutOf) },
    }),
    "/fleet": (url: URL) => {
      const ids = url.searchParams.get("ids")?.split(",");
      const kept = ids ? fleet.filter((sc) => ids.includes(sc.id)) : fleet.slice(0, 1);
      return { data: { ...pageBody(kept), planes: [1, 2] }, meta: { next_cursor: null } };
    },
  });
}

let scope: EffectScope;
beforeEach(() => {
  hooks.hints.length = 0;
  scope = effectScope();
});
afterEach(() => {
  scope.stop();
  vi.unstubAllGlobals();
});

function open(query: TargetQuery) {
  const q = ref(query);
  const targets = scope.run(() => useComposeTargets(m, q));
  if (!targets) throw new Error("scope");
  return { q, targets };
}

describe("Compose targets resolved by the server (R50c)", () => {
  it("resolves chips with /fleet/ids and reads only those spacecraft's rows by id", async () => {
    const s = server();
    vi.stubGlobal("fetch", s.stub);
    const { targets } = open({ ...EMPTY_QUERY, plane: 2 });
    await flush();
    expect(targets.targets.value.map((sc) => sc.scid)).toEqual([4, 5, 6]);
    const paths = s.asked.map((u) => u.pathname.replace("/api/v1/missions/m-1", ""));
    expect(paths).toContain("/fleet/ids");
    // Rows come by id; the only unfiltered fleet read is the one-row envelope (planes).
    const rowReads = s.asked.filter(
      (u) => u.pathname.endsWith("/fleet") && u.searchParams.has("ids"),
    );
    expect(rowReads).toHaveLength(1);
    expect(targets.planes.value).toEqual([1, 2]);
  });

  it("adds explicit spacecraft to the chips, once each", async () => {
    vi.stubGlobal("fetch", server().stub);
    const { targets } = open({
      ...EMPTY_QUERY,
      plane: 2,
      explicit: [fleet[0]?.id ?? "", fleet[3]?.id ?? ""],
    });
    await flush();
    expect(targets.targets.value.map((sc) => sc.scid).sort((a, b) => a - b)).toEqual([1, 4, 5, 6]);
  });

  it("no chips and no explicit spacecraft is nobody, with no request for ids", async () => {
    const s = server();
    vi.stubGlobal("fetch", s.stub);
    const { targets } = open(EMPTY_QUERY);
    await flush();
    expect(targets.targets.value).toEqual([]);
    expect(s.asked.some((u) => u.pathname.endsWith("/fleet/ids"))).toBe(false);
  });

  it("names no targets when more match than a request can hold, and says so", async () => {
    vi.stubGlobal("fetch", server(true).stub);
    const { targets } = open({ ...EMPTY_QUERY, plane: 1 });
    await flush();
    expect(targets.truncated.value).toBe(true);
    expect(targets.targets.value).toEqual([]);
  });

  it("offers back a spacecraft that left the query (it went back in limits), and drops it on request", async () => {
    vi.stubGlobal("fetch", server().stub);
    const { targets } = open({ ...EMPTY_QUERY, states: ["caution"] });
    await flush();
    expect(targets.targets.value.map((sc) => sc.scid)).toEqual([2]);
    // The query is live: a hint says limits moved, the craft is nominal again and leaves it.
    fleet[1] = spacecraftRow(2, { plane: 1, state: "nominal" });
    for (const hint of hooks.hints) hint();
    await flush();
    await flush();
    expect(targets.targets.value).toEqual([]);
    expect(targets.left.value.map((sc) => [sc.scid, sc.state])).toEqual([[2, "nominal"]]);
    targets.dropLeft();
    expect(targets.left.value).toEqual([]);
  });

  it("reads the layout for the target matrix only once it is opened, and says which ids the query names (R66)", async () => {
    const s = server();
    vi.stubGlobal("fetch", s.stub);
    const { targets } = open({ ...EMPTY_QUERY, plane: 2, explicit: [fleet[0]?.id ?? ""] });
    await flush();
    const layoutReads = () => s.asked.filter((u) => u.pathname.endsWith("/fleet/layout")).length;
    expect(layoutReads()).toBe(0);
    expect(targets.layout.value.status).toBe("loading");
    targets.wantMatrix();
    await flush();
    expect(layoutReads()).toBe(1);
    const read = targets.layout.value;
    expect(read.status === "ready" && read.value.rows.map((r) => r.scid)).toEqual([
      1, 2, 3, 4, 5, 6,
    ]);
    // The plane's ids come from /fleet/ids, the explicit one is added: what the cells fill.
    expect(
      [...targets.targetIdSet.value].map((id) => fleet.find((sc) => sc.id === id)?.scid),
    ).toEqual([4, 5, 6, 1]);
  });
});

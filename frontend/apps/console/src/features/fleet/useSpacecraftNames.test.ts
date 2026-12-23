import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, nextTick, ref, type EffectScope } from "vue";
import { missionId, scid, spacecraftId, type ApiResult, type MissionId } from "@/api/index.ts";
import { NAMES_CHUNK, type SpacecraftName } from "./api.ts";
import { clearSpacecraftNames, useSpacecraftNames } from "./useSpacecraftNames.ts";

const hooks = vi.hoisted(() => ({ invalidate: null as null | (() => void) }));
vi.mock("@/live/index.ts", () => ({
  useMissionInvalidation: (_m: unknown, _r: unknown, refetch: () => void) => {
    hooks.invalidate = refetch;
  },
}));

const craft = (n: number): SpacecraftName => ({
  id: spacecraftId(`sc-${n}`),
  name: `CRAFT-${n}`,
  scid: scid(n),
});
const idsOf = (...numbers: number[]) => numbers.map((n) => spacecraftId(`sc-${n}`));
const flush = async () => {
  for (let i = 0; i < 5; i++) await Promise.resolve();
  await nextTick();
};

type Call = {
  mission: MissionId;
  ids: readonly string[];
  signal: AbortSignal | undefined;
  settle: (r: ApiResult<readonly SpacecraftName[]>) => void;
};
function fakeFetcher() {
  const calls: Call[] = [];
  const fetcher = (
    m: MissionId,
    selector: { ids: readonly string[] } | { scids: readonly number[] },
    signal?: AbortSignal,
  ) =>
    new Promise<ApiResult<readonly SpacecraftName[]>>((resolve) => {
      if (!("ids" in selector)) throw new Error("ids only");
      calls.push({ mission: m, ids: selector.ids, signal, settle: resolve });
    });
  return { calls, fetcher: fetcher as never };
}
const found = (...numbers: number[]): ApiResult<readonly SpacecraftName[]> => ({
  ok: true,
  value: numbers.map(craft),
});

let scope: EffectScope;
beforeEach(() => {
  clearSpacecraftNames();
  scope = effectScope();
});
afterEach(() => scope.stop());

describe("useSpacecraftNames", () => {
  it("asks once for the distinct ids and answers nameOf with name and SCID", async () => {
    const { calls, fetcher } = fakeFetcher();
    const names = scope.run(() =>
      useSpacecraftNames(ref(missionId("m-1")), idsOf(2, 1, 2), fetcher),
    );
    expect(calls).toHaveLength(1);
    expect(calls[0]?.ids).toEqual(["sc-1", "sc-2"]);
    expect(names?.nameOf(spacecraftId("sc-1"))).toBeNull();
    calls[0]?.settle(found(1, 2));
    await flush();
    expect(names?.nameOf(spacecraftId("sc-2"))).toEqual(craft(2));
    expect(names?.state.value.status).toBe("ready");
  });

  it("splits more than one chunk into parallel requests, never one per spacecraft", async () => {
    const { calls, fetcher } = fakeFetcher();
    const many = Array.from({ length: NAMES_CHUNK * 2 + 5 }, (_, i) => i + 1);
    scope.run(() => useSpacecraftNames(ref(missionId("m-1")), idsOf(...many), fetcher));
    expect(calls.map((c) => c.ids.length)).toEqual([NAMES_CHUNK, NAMES_CHUNK, 5]);
  });

  it("makes no request when every id is cached, and asks only for the new ones", async () => {
    const { calls, fetcher } = fakeFetcher();
    const held = ref(idsOf(1, 2));
    const names = scope.run(() => useSpacecraftNames(ref(missionId("m-1")), held, fetcher));
    calls[0]?.settle(found(1, 2));
    await flush();
    held.value = idsOf(2, 1);
    await flush();
    expect(calls).toHaveLength(1);
    held.value = idsOf(1, 3);
    await flush();
    expect(calls).toHaveLength(2);
    expect(calls[1]?.ids).toEqual(["sc-3"]);
    calls[1]?.settle(found(3));
    await flush();
    expect(names?.nameOf(spacecraftId("sc-3"))?.scid).toBe(3);
  });

  it("does not ask again for an id the server does not know", async () => {
    const { calls, fetcher } = fakeFetcher();
    const held = ref(idsOf(1, 9));
    const names = scope.run(() => useSpacecraftNames(ref(missionId("m-1")), held, fetcher));
    calls[0]?.settle(found(1));
    await flush();
    expect(names?.nameOf(spacecraftId("sc-9"))).toBeNull();
    held.value = idsOf(9, 1);
    await flush();
    expect(calls).toHaveLength(1);
  });

  it("shares one mission's names between screens and drops them on a mission change", async () => {
    const { calls, fetcher } = fakeFetcher();
    const mission = ref<MissionId | null>(missionId("m-1"));
    const first = scope.run(() => useSpacecraftNames(mission, idsOf(1), fetcher));
    calls[0]?.settle(found(1));
    await flush();
    const other = effectScope();
    const second = other.run(() => useSpacecraftNames(ref(missionId("m-1")), idsOf(1), fetcher));
    expect(calls).toHaveLength(1);
    expect(second?.nameOf(spacecraftId("sc-1"))).toEqual(craft(1));
    other.stop();
    mission.value = missionId("m-2");
    await flush();
    expect(first?.nameOf(spacecraftId("sc-1"))).toBeNull();
    expect(calls[1]?.mission).toBe("m-2");
  });

  it("a spacecraft invalidation drops the cache and asks again for the held ids", async () => {
    const { calls, fetcher } = fakeFetcher();
    const names = scope.run(() => useSpacecraftNames(ref(missionId("m-1")), idsOf(1), fetcher));
    calls[0]?.settle(found(1));
    await flush();
    hooks.invalidate?.();
    await flush();
    expect(calls).toHaveLength(2);
    calls[1]?.settle({ ok: true, value: [{ ...craft(1), name: "RENAMED" }] });
    await flush();
    expect(names?.nameOf(spacecraftId("sc-1"))?.name).toBe("RENAMED");
  });

  it("fails with nothing to show, then retries", async () => {
    const { calls, fetcher } = fakeFetcher();
    const names = scope.run(() => useSpacecraftNames(ref(missionId("m-1")), idsOf(1), fetcher));
    calls[0]?.settle({ ok: false, error: { kind: "unavailable", status: 503, message: "down" } });
    await flush();
    expect(names?.state.value.status).toBe("failed");
    names?.retry();
    await flush();
    expect(calls).toHaveLength(2);
    calls[1]?.settle(found(1));
    await flush();
    expect(names?.state.value.status).toBe("ready");
  });

  it("keeps the names it has and marks the state stale when a later read fails", async () => {
    const { calls, fetcher } = fakeFetcher();
    const held = ref(idsOf(1));
    const names = scope.run(() => useSpacecraftNames(ref(missionId("m-1")), held, fetcher));
    calls[0]?.settle(found(1));
    await flush();
    held.value = idsOf(1, 2);
    await flush();
    calls[1]?.settle({ ok: false, error: { kind: "unavailable", status: 0, message: "gone" } });
    await flush();
    const state = names?.state.value;
    expect(state?.status === "ready" && state.stale?.reason).toBe("refresh_failed");
    expect(names?.nameOf(spacecraftId("sc-1"))).toEqual(craft(1));
    expect(names?.nameOf(spacecraftId("sc-2"))).toBeNull();
  });

  it("aborts the read in flight when the ids change, and ignores its answer", async () => {
    const { calls, fetcher } = fakeFetcher();
    const held = ref(idsOf(1));
    const names = scope.run(() => useSpacecraftNames(ref(missionId("m-1")), held, fetcher));
    held.value = idsOf(2);
    await flush();
    expect(calls[0]?.signal?.aborted).toBe(true);
    calls[0]?.settle(found(1));
    calls[1]?.settle(found(2));
    await flush();
    expect(names?.nameOf(spacecraftId("sc-2"))).toEqual(craft(2));
    expect(names?.nameOf(spacecraftId("sc-1"))).toBeNull();
  });

  it("is ready at once with no ids", async () => {
    const { calls, fetcher } = fakeFetcher();
    const names = scope.run(() => useSpacecraftNames(ref(missionId("m-1")), [], fetcher));
    await flush();
    expect(calls).toHaveLength(0);
    expect(names?.state.value.status).toBe("ready");
  });
});

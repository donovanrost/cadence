import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, nextTick, ref, type EffectScope } from "vue";
import { missionId, scid, spacecraftId, type ApiResult, type MissionId } from "@/api/index.ts";
import type { SpacecraftSearchPage } from "./api.ts";
import { SEARCH_DEBOUNCE_MS, useSpacecraftSearch } from "./useSpacecraftSearch.ts";

type Call = {
  mission: MissionId;
  q: string;
  signal: AbortSignal | undefined;
  settle: (r: ApiResult<SpacecraftSearchPage>) => void;
};
function fakeFetcher() {
  const calls: Call[] = [];
  const fetcher = (m: MissionId, q: string, signal?: AbortSignal) =>
    new Promise<ApiResult<SpacecraftSearchPage>>((resolve) => {
      calls.push({ mission: m, q, signal, settle: resolve });
    });
  return { calls, fetcher };
}
const page = (n: number, matched = n): ApiResult<SpacecraftSearchPage> => ({
  ok: true,
  value: {
    rows: Array.from({ length: n }, (_, i) => ({
      id: spacecraftId(`sc-${i + 1}`),
      name: `CRAFT-${i + 1}`,
      scid: scid(i + 1),
    })),
    matched,
    next: null,
  },
});
const flush = async () => {
  for (let i = 0; i < 5; i++) await Promise.resolve();
  await nextTick();
};

let scope: EffectScope;
beforeEach(() => {
  vi.useFakeTimers();
  scope = effectScope();
});
afterEach(() => {
  scope.stop();
  vi.useRealTimers();
});

describe("useSpacecraftSearch", () => {
  it("reads the first rows at once for an empty query and labels them Name · SCID n", async () => {
    const { calls, fetcher } = fakeFetcher();
    const search = scope.run(() => useSpacecraftSearch(ref(missionId("m-1")), ref(""), fetcher));
    expect(calls.map((c) => c.q)).toEqual([""]);
    expect(search?.status.value).toBe("loading");
    calls[0]?.settle(page(20, 312));
    await flush();
    expect(search?.status.value).toBe("idle");
    expect(search?.matched.value).toBe(312);
    expect(search?.options.value).toHaveLength(20);
    expect(search?.options.value[0]).toEqual({ value: "sc-1", label: "CRAFT-1 · SCID 1" });
  });

  it("debounces typing: one read for the settled text, the earlier call aborted", async () => {
    const { calls, fetcher } = fakeFetcher();
    const query = ref("");
    scope.run(() => useSpacecraftSearch(ref(missionId("m-1")), query, fetcher));
    query.value = "a";
    await nextTick();
    vi.advanceTimersByTime(SEARCH_DEBOUNCE_MS - 1);
    query.value = "au";
    await nextTick();
    vi.advanceTimersByTime(SEARCH_DEBOUNCE_MS - 1);
    expect(calls).toHaveLength(1);
    vi.advanceTimersByTime(1);
    await nextTick();
    expect(calls.map((c) => c.q)).toEqual(["", "au"]);
    expect(calls[0]?.signal?.aborted).toBe(true);
  });

  it("keeps the last rows while the next read runs, and on a failure shows failed with Retry", async () => {
    const { calls, fetcher } = fakeFetcher();
    const query = ref("");
    const search = scope.run(() => useSpacecraftSearch(ref(missionId("m-1")), query, fetcher));
    calls[0]?.settle(page(3));
    await flush();
    query.value = "x";
    await nextTick();
    vi.advanceTimersByTime(SEARCH_DEBOUNCE_MS);
    await nextTick();
    expect(search?.status.value).toBe("loading");
    expect(search?.options.value).toHaveLength(3);
    calls[1]?.settle({ ok: false, error: { kind: "unavailable", status: 503, message: "down" } });
    await flush();
    expect(search?.status.value).toBe("failed");
    expect(search?.options.value).toHaveLength(3);
    search?.retry();
    await flush();
    expect(calls).toHaveLength(3);
    calls[2]?.settle(page(1));
    await flush();
    expect(search?.status.value).toBe("idle");
    expect(search?.options.value).toHaveLength(1);
  });

  it("is failed with no rows when the very first read fails", async () => {
    const { calls, fetcher } = fakeFetcher();
    const search = scope.run(() => useSpacecraftSearch(ref(missionId("m-1")), ref(""), fetcher));
    calls[0]?.settle({ ok: false, error: { kind: "malformed", message: "bad body" } });
    await flush();
    expect(search?.status.value).toBe("failed");
    expect(search?.options.value).toEqual([]);
  });

  it("drops the rows of another mission and pauses with no mission", async () => {
    const { calls, fetcher } = fakeFetcher();
    const mission = ref<MissionId | null>(missionId("m-1"));
    const search = scope.run(() => useSpacecraftSearch(mission, ref(""), fetcher));
    calls[0]?.settle(page(2));
    await flush();
    mission.value = missionId("m-2");
    await flush();
    expect(calls[1]?.mission).toBe("m-2");
    expect(search?.options.value).toEqual([]);
    mission.value = null;
    await flush();
    expect(calls).toHaveLength(2);
  });
});

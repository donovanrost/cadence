import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, nextTick, ref } from "vue";
import { missionId } from "@/api/index.ts";
import { fakeServer } from "@/features/fleet/fixtures.test-support.ts";
import { useSpacecraftHits } from "./useSpacecraftHits.ts";

const flush = async () => {
  for (let i = 0; i < 40; i++) await Promise.resolve();
  await nextTick();
};
beforeEach(() => vi.useFakeTimers());
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe("the palette's spacecraft (R50c: the server's name search, never the fleet)", () => {
  it("asks once typing settles, with the text, and keeps the last rows while the next read is out", async () => {
    const s = fakeServer({
      "/spacecraft/names": (url: URL) => ({
        data: {
          names: [{ id: "sc-312", name: "HIT " + String(url.searchParams.get("q")), scid: 312 }],
          matched: 1,
        },
        meta: { next_cursor: null },
      }),
    });
    vi.stubGlobal("fetch", s.stub);
    const text = ref("");
    const scope = effectScope();
    const hits = scope.run(() => useSpacecraftHits(ref(missionId("m-1")), text, 120));
    if (!hits) throw new Error("scope");
    await flush();
    expect(s.asked).toHaveLength(0);
    text.value = "31";
    text.value = "312";
    await nextTick();
    expect(hits.pending.value).toBe(true);
    await vi.advanceTimersByTimeAsync(120);
    await flush();
    expect(s.asked).toHaveLength(1);
    expect(s.asked[0]?.searchParams.get("q")).toBe("312");
    expect(hits.rows.value.map((r) => r.name)).toEqual(["HIT 312"]);
    expect(hits.pending.value).toBe(false);
    text.value = "";
    await vi.advanceTimersByTimeAsync(120);
    await flush();
    expect(hits.rows.value).toEqual([]);
    scope.stop();
  });
});

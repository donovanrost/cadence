import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, nextTick, ref } from "vue";
import { missionId } from "@/api/index.ts";
import { fakeServer } from "@/features/fleet/fixtures.test-support.ts";
import { useRequestHits } from "./useRequestHits.ts";

const flush = async () => {
  for (let i = 0; i < 40; i++) await Promise.resolve();
  await nextTick();
};
beforeEach(() => vi.useFakeTimers());
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe("the palette's requests (R80: the Commands search, never the mission's whole list)", () => {
  it("asks nothing for blank or over-long text, and one page of 25 with q for settled text", async () => {
    const s = fakeServer({
      "/command-groups": { data: { groups: [] }, meta: { next_cursor: null, counts: null } },
    });
    vi.stubGlobal("fetch", s.stub);
    const text = ref("");
    const scope = effectScope();
    const hits = scope.run(() => useRequestHits(ref(missionId("m-1")), text, 100));
    if (!hits) throw new Error("scope");
    await flush();
    expect(s.asked).toHaveLength(0);
    text.value = "x".repeat(101);
    await vi.advanceTimersByTimeAsync(100);
    await flush();
    expect(s.asked).toHaveLength(0);
    text.value = "reset";
    await vi.advanceTimersByTimeAsync(100);
    await flush();
    expect(s.asked.length).toBeGreaterThan(0);
    for (const url of s.asked) {
      expect(url.searchParams.get("q")).toBe("reset");
      expect(url.searchParams.get("limit")).toBe("25");
    }
    scope.stop();
  });

  it("puts open requests ahead of closed matches, and asks the closed tab only for what room is left (R107)", async () => {
    const row = (id: string, state: string) => ({
      id,
      state,
      title: id,
      requested_by: { actor_kind: "user", user_id: "user-1" },
      requested_at: "2026-11-08T02:00:00Z",
      requested_approver_user_id: null,
      member_count: 1,
      target_count: 1,
      command_count: 1,
      second_go_required: false,
      awaiting_me: false,
      operation_id: null,
    });
    // 25 closed matches fill a page; the one open request is in the queued tab.
    const closed = Array.from({ length: 25 }, (_, i) => row(`closed-${i}`, "aborted"));
    const s = fakeServer({
      "/command-groups": (url) => {
        const tab = url.searchParams.get("tab");
        const groups =
          tab === "queued" ? [row("open-1", "queued")] : tab === "closed" ? closed : [];
        return { data: { groups }, meta: { next_cursor: null, counts: null } };
      },
    });
    vi.stubGlobal("fetch", s.stub);
    const text = ref("reset");
    const scope = effectScope();
    const hits = scope.run(() => useRequestHits(ref(missionId("m-1")), text, 100));
    if (!hits) throw new Error("scope");
    await vi.advanceTimersByTimeAsync(100);
    await flush();
    const ids = hits.rows.value.map((r) => r.id);
    expect(ids[0]).toBe("open-1");
    expect(ids).toHaveLength(25);
    expect(ids).not.toContain("closed-24");
    const tabs = s.asked.map((u) => u.searchParams.get("tab"));
    expect(tabs).toEqual(expect.arrayContaining(["awaiting", "pending", "queued", "closed"]));
    scope.stop();
  });

  it("asks no closed tab when the open ones fill the page", async () => {
    const row = (id: string) => ({
      id,
      state: "queued",
      title: id,
      requested_by: { actor_kind: "user", user_id: "user-1" },
      requested_at: "2026-11-08T02:00:00Z",
      requested_approver_user_id: null,
      member_count: 1,
      target_count: 1,
      command_count: 1,
      second_go_required: false,
      awaiting_me: false,
      operation_id: null,
    });
    const s = fakeServer({
      "/command-groups": (url) => ({
        data: {
          groups:
            url.searchParams.get("tab") === "queued"
              ? Array.from({ length: 25 }, (_, i) => row(`open-${i}`))
              : [],
        },
        meta: { next_cursor: null, counts: null },
      }),
    });
    vi.stubGlobal("fetch", s.stub);
    const scope = effectScope();
    const hits = scope.run(() => useRequestHits(ref(missionId("m-1")), ref("x"), 100));
    if (!hits) throw new Error("scope");
    await vi.advanceTimersByTimeAsync(100);
    await flush();
    expect(hits.rows.value).toHaveLength(25);
    expect(s.asked.map((u) => u.searchParams.get("tab"))).not.toContain("closed");
    scope.stop();
  });
});

import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId } from "@/api/index.ts";
import { fakeServer } from "@/features/fleet/fixtures.test-support.ts";
import { fetchWaitingGroups } from "./api/index.ts";

afterEach(() => vi.unstubAllGlobals());

const body = {
  data: {
    passes: [
      {
        reservation_id: "res-1",
        groups: [{ id: "g-1", title: "Low power safe", command_count: 2 }],
      },
    ],
    unplaced: [{ id: "g-2", title: "Hand started", command_count: 1 }],
  },
  meta: { groups: 2, more: false },
};

describe("the groups waiting on a pass (R80, QA-5501)", () => {
  it("asks for no progress and no page, and reads passes, unplaced groups and the cut flag", async () => {
    const s = fakeServer({ "/command-groups/waiting": body });
    vi.stubGlobal("fetch", s.stub);
    const r = await fetchWaitingGroups(missionId("m-1"));
    expect(s.asked).toHaveLength(1);
    expect(s.asked[0]?.search).toBe("");
    expect(r.ok && r.value.passes[0]?.groups[0]?.title).toBe("Low power safe");
    expect(r.ok && r.value.unplaced.map((g) => g.id)).toEqual(["g-2"]);
    expect(r.ok && r.value.more).toBe(false);
  });

  it("is malformed, not silently empty, when a group has no title", async () => {
    const bad = structuredClone(body);
    delete (bad.data.unplaced[0] as { title?: string }).title;
    vi.stubGlobal("fetch", fakeServer({ "/command-groups/waiting": bad }).stub);
    const r = await fetchWaitingGroups(missionId("m-1"));
    expect(r.ok).toBe(false);
  });
});

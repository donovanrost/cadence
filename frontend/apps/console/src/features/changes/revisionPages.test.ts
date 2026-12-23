import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId as missionIdReader } from "@/api/index.ts";
import { fetchEntityRevisionsPage, fetchRevisionPage } from "./api/index.ts";

afterEach(() => vi.unstubAllGlobals());

const mission = missionIdReader("m");
const summary = {
  revision: 3,
  kind: "change_set",
  live: true,
  applied_at: "2026-12-19T10:00:00Z",
  applied_by: { kind: "system", id: "cadence", name: "Cadence" },
  reason: "rollout",
  summary: "rollout",
  entry_count: 120,
  change_set_id: null,
  rolls_back_to: null,
  approvals: [],
  activation_id: null,
  generation: null,
};
const entry = (i: number) => ({
  revision: 3,
  kind: "spacecraft_profile",
  entity_id: `profile-${i}`,
  op: "update",
  paths: ["a"],
  fields: [{ path: "a", before: 1, after: 2 }],
});

function stub(data: unknown, seen: string[]) {
  vi.stubGlobal("fetch", (url: string) => {
    seen.push(String(url));
    return Promise.resolve(new Response(JSON.stringify({ data }), { status: 200 }));
  });
}

describe("fetchRevisionPage", () => {
  it("asks for a page after the cursor and returns the entries, the total and the next cursor", async () => {
    const seen: string[] = [];
    stub({ ...summary, entries: [entry(1), entry(2)], entry_total: 120, next_after: 49 }, seen);
    const r = await fetchRevisionPage(
      { missionId: mission, revision: 3 },
      "9",
      new AbortController().signal,
    );
    if (!r.ok) throw new Error("failed");
    expect(seen[0]).toContain("/config/revisions/3?limit=50&after=9");
    expect(r.value.items).toHaveLength(2);
    expect(r.value.next).toBe("49");
    expect(r.value.meta.entry_total).toBe(120);
    expect(r.value.meta.reason).toBe("rollout");
  });

  it("ends on a page with no next position", async () => {
    stub({ ...summary, entries: [entry(1)], entry_total: 1, next_after: null }, []);
    const r = await fetchRevisionPage(
      { missionId: mission, revision: 3 },
      null,
      new AbortController().signal,
    );
    if (!r.ok) throw new Error("failed");
    expect(r.value.next).toBeNull();
  });
});

describe("fetchEntityRevisionsPage", () => {
  it("pages by revision number below the cursor", async () => {
    const seen: string[] = [];
    stub({ revisions: [{ ...summary, entries: [entry(1)] }], next_before: 3 }, seen);
    const r = await fetchEntityRevisionsPage(
      { missionId: mission, kind: "spacecraft_profile", entityId: "profile-1" },
      "9",
      new AbortController().signal,
    );
    if (!r.ok) throw new Error("failed");
    expect(seen[0]).toContain("limit=25");
    expect(seen[0]).toContain("before=9");
    expect(r.value.items).toHaveLength(1);
    expect(r.value.next).toBe("3");
  });
});

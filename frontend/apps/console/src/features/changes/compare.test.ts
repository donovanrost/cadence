import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId as missionIdReader } from "@/api/index.ts";
import { fetchComparisonPage } from "./api/index.ts";

afterEach(() => vi.unstubAllGlobals());

describe("fetchComparisonPage", () => {
  it("maps compare entries into revision entries (latest touching revision, field paths)", async () => {
    vi.stubGlobal("fetch", () =>
      Promise.resolve(
        new Response(
          JSON.stringify({
            data: {
              from: 6,
              to: 8,
              entries: [
                {
                  entity_id: "spacecraft-earendil-001",
                  fields: [{ after: 6, before: 4, path: "spacecraft_type_version" }],
                  kind: "spacecraft",
                  op: "update",
                  revisions: [7, 8],
                },
              ],
              entry_total: 3,
              next_after: "spacecraft:spacecraft-earendil-001",
            },
          }),
          { status: 200 },
        ),
      ),
    );
    const r = await fetchComparisonPage(
      { missionId: missionIdReader("m"), from: 6, to: 8 },
      null,
      new AbortController().signal,
    );
    if (!r.ok) throw new Error("failed");
    expect(r.value.items[0]).toMatchObject({
      revision: 8,
      revisions: [7, 8],
      paths: ["spacecraft_type_version"],
      entity_name: null,
    });
    expect(r.value.next).toBe("spacecraft:spacecraft-earendil-001");
    expect(r.value.meta.entry_total).toBe(3);
  });
});

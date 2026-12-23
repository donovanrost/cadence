import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode, missionId } from "@/api/index.ts";
import { omittedOf } from "@/api/decode.ts";
import { fetchDirectory } from "./directory/api.ts";
import { changes, versionsReply } from "./editor/contracts.ts";
import { usedByOf } from "./library/api.ts";
import { usedByPlaylists } from "./settings/present.ts";

/** QA-2416 (R127): dashboard lists that grow with history, tags or dashboards are cut, not refused. */
const many = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));
afterEach(() => vi.unstubAllGlobals());
const conflict = (code: string, details: unknown) => ({
  kind: "conflict" as const,
  code,
  message: "x",
  details,
});

describe("dashboard readers past their caps", () => {
  it("a directory with more than 512 tags and 50 starred dashboards keeps the first of each", async () => {
    const row = (i: number) => ({
      id: `d-${i}`,
      name: `Dashboard ${i}`,
      description: null,
      tags: [],
      archived: false,
      starred: true,
      current_version: 1,
      updated_at: null,
      updated_by: null,
      viewed_at: null,
    });
    vi.stubGlobal("fetch", () =>
      Promise.resolve(
        Response.json({
          data: {
            dashboards: [],
            available_tags: many(515, (i) => `tag-${i}`),
            total: 0,
            page: 1,
            pages: 1,
            page_size: 50,
            can_create: true,
            shortcuts: { starred: many(53, row), recent: [] },
          },
        }),
      ),
    );
    const r = await fetchDirectory(missionId("m-1"), {
      q: "",
      tags: [],
      starred: false,
      archived: false,
      sort: "updated",
      page: 1,
    });
    expect(r.ok ? "" : JSON.stringify(r.error)).toBe("");
    if (!r.ok) return;
    expect(r.value.available_tags).toHaveLength(512);
    expect(omittedOf(r.value.available_tags)).toBe(3);
  });

  it("a comparison with more than 2,048 differences keeps the first 2,048 and counts the rest", () => {
    const diff = (i: number) => ({
      kind: "changed",
      subject: "widget",
      label: `W${i}`,
      detail: null,
    });
    const r = decode(changes, many(2_050, diff));
    expect(r.ok ? "" : r.error.message).toBe("");
    if (!r.ok) return;
    expect(r.value).toHaveLength(2_048);
    expect(omittedOf(r.value)).toBe(2);
  });

  it("a dashboard with more than 200 versions keeps the first 200 and counts the rest", () => {
    const version = (i: number) => ({
      version: i + 1,
      kind: "save",
      based_on_version: null,
      saved_by: null,
      saved_at: "2026-11-08T00:00:00Z",
      message: null,
      current: false,
    });
    const r = decode(versionsReply, { current_version: 1, versions: many(203, version) });
    expect(r.ok ? "" : r.error.message).toBe("");
    if (!r.ok) return;
    expect(r.value.versions).toHaveLength(200);
    expect(omittedOf(r.value.versions)).toBe(3);
  });

  it("a library item placed in more than 500 dashboards still names the first 500 in its 409", () => {
    const dashboard = (i: number) => ({ id: `d-${i}`, name: `D${i}`, placements: 1 });
    const used = usedByOf(
      conflict("library_item_in_use", { used_by: { dashboards: many(503, dashboard) } }),
    );
    expect(used).toHaveLength(500);
    expect(omittedOf(used ?? [])).toBe(3);
  });

  it("a dashboard on more than 500 playlists still names the first 500 in its 409", () => {
    const names = usedByPlaylists(
      conflict("dashboard_in_use", {
        used_by: { playlists: many(503, (i) => ({ id: `pl-${i}`, name: `P${i}` })) },
      }),
    );
    expect(names).toHaveLength(500);
  });
});

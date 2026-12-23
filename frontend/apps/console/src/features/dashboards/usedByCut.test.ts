import { describe, expect, it } from "vite-plus/test";
import { usedByOf, usedInWords } from "./library/api.ts";
import { usedByPlaylists } from "./settings/present.ts";
import { decoders } from "@/api";

/** QA-13301: the lists a dashboard's 409s name, past their cut, still count every one. */
const conflict = (code: string, details: unknown) => ({
  kind: "conflict" as const,
  code,
  message: "x",
  details,
});
const many = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));

describe("what a dashboard's refusals count past the cut", () => {
  it("a library item placed in 503 dashboards says 503 and the first 500", () => {
    const used = usedByOf(
      conflict("library_item_in_use", {
        used_by: {
          dashboards: many(503, (i) => ({ id: `d-${i}`, name: `D${i}`, placements: 1 })),
        },
      }),
    );
    const words = usedInWords(used ?? []);
    expect(words).toMatch(/^Used in 503 dashboards: D0, /);
    expect(words).toMatch(/\(first 500 of 503\)\.$/);
  });

  it("a dashboard on 503 playlists keeps the count for the sheet that names them", () => {
    const names = usedByPlaylists(
      conflict("dashboard_in_use", {
        used_by: { playlists: many(503, (i) => ({ id: `pl-${i}`, name: `P${i}` })) },
      }),
    );
    expect(names).toHaveLength(500);
    expect(decoders.cutTotal(names ?? [])).toBe(503);
    expect(decoders.joinCut(names ?? [])).toMatch(/\(first 500 of 503\)$/);
  });
});

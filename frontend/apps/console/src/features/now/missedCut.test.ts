import { describe, expect, it } from "vite-plus/test";
import { decoders } from "@/api";
import { decode, scid, spacecraftId } from "@/api/index.ts";
import { missedPassReader, missedPassRows, type MissedItem } from "./sources.ts";

/** QA-13301: a spacecraft's missed passes past the reader's cut of 100 are still counted. */
describe("missed passes past the cut", () => {
  it("the row counts every missed pass, not the ones listed", () => {
    const wire = {
      reservation_id: "r",
      station: { ref: "svb", id: "st", code: "SVB-1", name: "S" },
      planned_aos: "2026-11-15T03:10:00Z",
      outcome: "missed",
      cause: null,
      owner: null,
    };
    const read = <T>(reader: Parameters<typeof decode<T>>[0], raw: unknown): T => {
      const r = decode(reader, raw);
      if (!r.ok) throw new Error(r.error.message);
      return r.value;
    };
    const one = read(missedPassReader, wire);
    const list = decoders.withOmitted(
      Array.from({ length: 100 }, () => one),
      40,
    );
    const item: MissedItem = {
      id: "m-1",
      priority: 2,
      state: "caution",
      scName: "EARENDIL-001",
      spacecraftId: read(spacecraftId, "sc-1"),
      scid: read(scid, 1),
      missed: list,
      missedTotal: decoders.cutTotal(list),
      next: null,
    };
    const [row] = missedPassRows([item], 6 * 3600);
    expect(row?.title).toContain("140 missed passes");
  });
});

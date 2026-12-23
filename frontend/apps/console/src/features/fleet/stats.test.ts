import { describe, expect, it } from "vite-plus/test";
import { fleetOf, matchedCountsOf, spacecraftRow } from "./fixtures.test-support.ts";
import { statTiles } from "./stats.ts";

/** R66 (QA-5005): a filtered Fleet counts the spacecraft the filter keeps, not the mission. */
describe("statTiles under a filter", () => {
  const rows = [
    spacecraftRow(1, { state: "critical", in_contact: true }),
    spacecraftRow(2, { state: "critical", in_contact: false }),
    spacecraftRow(3),
    spacecraftRow(4),
  ];
  const fleet = fleetOf(rows, {
    counts: { ...fleetOf(rows).counts, in_contact: 1, passes_next_2h: 6, critical_delta_1h: 1 },
  });
  const tile = (tiles: ReturnType<typeof statTiles>, label: string) =>
    tiles.find((t) => t.label === label);

  it("counts the mission when nothing is filtered", () => {
    const tiles = statTiles(fleet);
    expect(tile(tiles, "Critical")?.value).toBe(2);
    expect(tile(tiles, "Nominal")).toMatchObject({ value: 2, denominator: 4 });
    expect(tile(tiles, "In contact")).toMatchObject({ value: 1, caption: "6 passes next 2 h" });
  });

  it("counts the rows the filter keeps, against their own total", () => {
    const kept = rows.slice(0, 2);
    const tiles = statTiles(fleet, { ...matchedCountsOf(kept), in_contact: 1 });
    expect(tile(tiles, "Critical")?.value).toBe(2);
    expect(tile(tiles, "Nominal")).toMatchObject({ value: 0, denominator: 2 });
    // The mission's passes and last-hour change are not per filter, and are not shown as if they were.
    expect(tile(tiles, "In contact")).toMatchObject({ value: 1, caption: "in this filter" });
    expect(tile(tiles, "Critical")?.caption).toBe("out of limits");
  });

  it("keeps an untracked contact count untracked under a filter", () => {
    const tiles = statTiles(fleet, matchedCountsOf(rows.slice(2)));
    expect(tile(tiles, "In contact")).toMatchObject({ value: null, caption: "not tracked yet" });
    expect(tile(tiles, "Critical")?.value).toBe(0);
  });
});

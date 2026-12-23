import { describe, expect, it } from "vite-plus/test";
import { spacecraftRow } from "@/features/fleet/fixtures.test-support.ts";
import {
  grouped,
  groupJump,
  parseQuery,
  PER_GROUP,
  rowsOf,
  search,
  type PageEntry,
} from "./results.ts";
import type { TelemetryPoint } from "@/features/telemetry/index.ts";
import { pointItems, telemetryQuery } from "./telemetry.ts";
import { pointId as pointIdReader } from "@/api/index.ts";

const fleet = Array.from({ length: 500 }, (_, i) => spacecraftRow(i + 1));
const pages: PageEntry[] = [
  { name: "ops.now", title: "Now", mode: "ops" },
  { name: "ops.contacts", title: "Contacts", mode: "ops" },
];

describe("palette search", () => {
  it("puts the exact SCID first for numeric queries", () => {
    const items = search("312", fleet, [], pages, true);
    expect(items[0]?.title).toBe("EARENDIL-312");
    expect(items[0]?.hint).toBe("SCID 312");
    expect(items[0]?.commandTo).toEqual({
      name: "ops.commands.new",
      query: { targets: "sc:spacecraft-earendil-312" },
    });
  });

  it("offers no command entries without command access (DECISIONS #38)", () => {
    const items = search("312", fleet, [], pages, false);
    expect(items[0]?.commandTo).toBeNull();
    expect(items.filter((i) => i.group === "Actions")).toEqual([]);
  });

  it("offers 'Command …' for a narrow spacecraft match", () => {
    const actions = search("312", fleet, [], pages, true).filter((i) => i.group === "Actions");
    expect(actions.map((a) => a.title)).toEqual(["Command EARENDIL-312…"]);
  });

  it("shows pages (not spacecraft) for an empty query", () => {
    expect(search("", fleet, [], pages, true).map((i) => i.group)).toEqual(["Pages", "Pages"]);
  });

  it("honours prefixes and finds pages by title", () => {
    expect(parseQuery("# 31")).toEqual({ text: "31", only: "spacecraft" });
    expect(search("#contacts", fleet, [], pages, true)).toEqual([]);
    expect(search(">set_", fleet, [], pages, true)).toEqual([]);
    expect(search("cont", fleet, [], pages, true).map((i) => i.title)).toEqual(["Contacts"]);
  });

  it("caps groups at five rows unless expanded", () => {
    const items = search("earendil", fleet, [], pages, true);
    const [first] = grouped(items, new Set());
    expect(first?.items).toHaveLength(PER_GROUP);
    expect(first?.more).toBe(500 - PER_GROUP);
    expect(grouped(items, new Set(["Spacecraft"]))[0]?.items).toHaveLength(500);
  });
});

/** R66 (QA-5008): a spacecraft row says its state, worst point, plane and profile once its row is read (Palette.md). */
describe("palette spacecraft rows", () => {
  const critical = spacecraftRow(312, {
    state: "critical",
    plane: 7,
    profile: { id: "p1", name: "Earendil Block 1", version: 4 },
    worst_point: {
      point_id: pointIdReader("EPS.VBAT"),
      point_name: "VBAT",
      value: null,
      limit_state: "critical",
      raw_limit_state: null,
      received_at: null,
      source: "catalog_monitoring",
      evaluated_at: null,
    },
  });
  const found = [critical, spacecraftRow(31)];
  const factsOf = (id: string) => (id === critical.id ? critical : null);

  it("reads `Critical · VBAT · Live alarm · plane 07 · Earendil Block 1` with the state mark", () => {
    const [row] = search("312", found, [], pages, true, factsOf);
    expect(row).toMatchObject({
      title: "EARENDIL-312",
      hint: "SCID 312",
      subtitle: "Critical · VBAT · Live alarm · plane 07 · Earendil Block 1",
      state: "crit",
    });
  });

  it("says only what the search knows, and no state, until the row is read", () => {
    const [row] = search("312", found, [], pages, true);
    expect(row).toMatchObject({ subtitle: "Open spacecraft", state: null });
    const [other] = search("31", [spacecraftRow(31)], [], pages, true, factsOf);
    expect(other).toMatchObject({ subtitle: "Open spacecraft", state: null });
  });

  it("says Nominal, plane and profile for a craft with no worst point", () => {
    const quiet = spacecraftRow(31);
    const [row] = search("31", [quiet], [], pages, true, () => quiet);
    expect(row?.subtitle).toBe("Nominal · plane 02 · Earendil Block 1");
    expect(row?.state).toBe("nominal");
  });
});

describe("palette rows (qa #12, #13)", () => {
  it("adds a 'show all' option per capped group and jumps between groups", () => {
    const rows = rowsOf(grouped(search("earendil", fleet, [], pages, true), new Set()));
    expect(rows.find((r) => r.kind === "more")).toMatchObject({
      key: "more-Spacecraft",
      total: 500,
    });
    const mixed = rowsOf(grouped(search("3", fleet, [], pages, true), new Set()));
    const firstAction = mixed.findIndex((r) => r.group !== "Spacecraft");
    expect(groupJump(mixed, 0, false)).toBe(firstAction === -1 ? 0 : firstAction);
    expect(groupJump(mixed, 0, true)).toBe(mixed.findIndex((r) => r.group === mixed.at(-1)?.group));
  });
});

describe("palette telemetry (M23)", () => {
  const point = (id: string, latest: TelemetryPoint["latest"] = null): TelemetryPoint => ({
    id: pointIdReader(id),
    name: id.split(".").at(-1) ?? id,
    description: null,
    has_limits: undefined,
    unit: "V",
    subsystem: "EPS",
    type: "numeric",
    latest,
  });

  it("scopes `312 vbat` to the spacecraft and needs 2+ characters otherwise", () => {
    expect(telemetryQuery("312 vbat", fleet)?.spacecraft?.scid).toBe(312);
    expect(telemetryQuery("312 vbat", fleet)?.q).toBe("vbat");
    expect(telemetryQuery("vbat", fleet)).toEqual({ q: "vbat", spacecraft: null });
    expect(telemetryQuery("v", fleet)).toBeNull();
  });

  it("writes `312 › VBAT` rows with the latest value and plots on ↵", () => {
    const sc = fleet.find((s) => s.scid === 312) ?? null;
    const [row] = pointItems(
      [
        point("EPS.VBAT", {
          value: 23.1,
          received_at: null,
          limit_state: "critical",
          source: undefined,
        }),
      ],
      sc,
    );
    expect(row).toMatchObject({
      group: "Telemetry",
      title: "312 › VBAT",
      subtitle: "23.1 V · EPS · EPS.VBAT",
      state: "crit",
      to: { name: "ops.telemetry", query: { sc: "312", p: "EPS.VBAT" } },
    });
    expect(pointItems([point("EPS.VBAT")], null)[0]?.subtitle).toBe("EPS · EPS.VBAT");
  });
});

import { describe, expect, it } from "vite-plus/test";
import { decoders as d } from "@/api";
import { alternativesReader, repairDiffReader } from "./plan-actions.ts";

/** QA-2416 (R127): a repair's and an alternatives' lists thin past their cap instead of failing. */

const rep = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));
const station = { ref: "KIR", id: "gs-kir", code: "KIR", name: "Kiruna" };
const pass = (i: number) => ({
  snapshot_id: `s-${i}`,
  spacecraft_id: "sc-1",
  station,
  starts_at: "2026-12-18T09:00:00Z",
  ends_at: "2026-12-18T09:10:00Z",
});
const diff = (over: Record<string, unknown>) => ({
  kept: [],
  moved: [],
  dropped: [],
  added: [],
  totals: {},
  ...over,
});
const alternative = (i: number, clashes: unknown[] = []) => ({
  ...pass(i),
  requirement_id: null,
  synthetic: false,
  max_elevation_deg: null,
  elevation_source: null,
  predicted_pass_id: null,
  tca: null,
  no_predicted_pass: null,
  effect: {
    rule_met_after: true,
    contacts_after: { have: 1, need: 1 },
    clashes_with: clashes,
  },
});
const alternatives = (list: unknown[]) => ({
  plan_id: "p",
  version: 1,
  spacecraft_id: "sc-1",
  rule_met: true,
  contacts: { have: 1, need: 1 },
  alternatives: list,
});

describe("repair diff past its caps (QA-2416)", () => {
  const lists: readonly [string, (n: number) => unknown[]][] = [
    ["kept", (n) => rep(n, pass)],
    ["dropped", (n) => rep(n, pass)],
    ["added", (n) => rep(n, pass)],
    [
      "moved",
      (n) => rep(n, (i) => ({ spacecraft_id: "sc-1", from: pass(i), to: pass(i), offset_s: 60 })),
    ],
    ["covered", (n) => rep(n, (i) => ({ ...pass(i), covered_by: "b-1" }))],
  ];
  it.each(lists)("%s: reads the first 5000 and counts the rest", (key, make) => {
    const read = repairDiffReader(diff({ [key]: make(5_004) })) as Record<
      string,
      readonly unknown[]
    >;
    expect(read[key]).toHaveLength(5_000);
    expect(d.omittedOf(read[key] ?? [])).toBe(4);
  });
});

describe("alternatives past their caps (QA-2416)", () => {
  it("reads the first 2000 alternatives and counts the rest", () => {
    const read = alternativesReader(alternatives(rep(2_003, (i) => alternative(i))));
    expect(read.alternatives).toHaveLength(2_000);
    expect(d.omittedOf(read.alternatives)).toBe(3);
  });
  it("reads the first 1000 clashing passes of one alternative", () => {
    const read = alternativesReader(
      alternatives([
        alternative(
          0,
          rep(1_002, (i) => `s-${i}`),
        ),
      ]),
    );
    const clashes = read.alternatives[0]?.effect.clashes_with ?? [];
    expect(clashes).toHaveLength(1_000);
    expect(d.omittedOf(clashes)).toBe(2);
  });
});

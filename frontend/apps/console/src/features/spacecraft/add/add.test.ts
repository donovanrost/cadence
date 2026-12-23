import { describe, expect, it } from "vite-plus/test";
import {
  checkClashes,
  generateRows,
  manifestRows,
  nextFreeScid,
  rangeLabel,
  scidStartHint,
  type ProposedSpacecraft,
} from "./batch.ts";
import { guessMapping, parseCsv, readRows } from "./manifest.ts";
import { expandName, parsePattern } from "./naming.ts";

const pattern = (source: string) => {
  const result = parsePattern(source);
  if (!result.ok) throw new Error(result.message);
  return result.pattern;
};

describe("naming patterns", () => {
  it("expands scid and padded index tokens", () => {
    expect(expandName(pattern("EARENDIL-{scid}"), { scid: 501, n: 1 })).toBe("EARENDIL-501");
    expect(expandName(pattern("B2-{n:03}"), { scid: 501, n: 7 })).toBe("B2-007");
    expect(expandName(pattern("{n}"), { scid: 1, n: 12 })).toBe("12");
  });

  it("rejects unknown tokens and stray braces, and flags patterns without a token", () => {
    expect(parsePattern("SC-{plane}").ok).toBe(false);
    expect(parsePattern("SC-{n:3}").ok).toBe(false);
    expect(parsePattern("SC-{scid").ok).toBe(false);
    expect(parsePattern("  ").ok).toBe(false);
    expect(pattern("FIXED").unique).toBe(false);
  });
});

describe("manifest CSV", () => {
  it("parses quoted fields, CRLF and a BOM, and maps columns by synonym", () => {
    const parsed = parseCsv('﻿Name,SCID,"NORAD id",Plane\r\n"A, one",501,61240,11\r\nB,502,,11\r\n');
    expect(parsed.ok).toBe(true);
    if (!parsed.ok) return;
    const mapping = guessMapping(parsed.header);
    expect(mapping).toMatchObject({ name: 0, scid: 1, norad: 2, plane: 3, slot: null });
    const rows = readRows(parsed.header, parsed.rows, mapping);
    expect(rows[0]).toMatchObject({ line: 2, name: "A, one", scid: 501, norad: 61240 });
    expect(rows[1]).toMatchObject({ norad: null, problems: [] });
  });

  it("reports bad cells instead of coercing them", () => {
    const parsed = parseCsv("name,scid\nA,5x1\nB,70000\n");
    if (!parsed.ok) throw new Error(parsed.message);
    const rows = readRows(parsed.header, parsed.rows, guessMapping(parsed.header));
    expect(rows.map((r) => r.scid)).toEqual([null, null]);
    expect(rows[0]?.problems[0]?.field).toBe("scid");
  });

  it("rejects an unterminated quote and a header without rows", () => {
    expect(parseCsv('name\n"open').ok).toBe(false);
    expect(parseCsv("name,scid\n").ok).toBe(false);
  });
});

describe("batch", () => {
  it("generates consecutive SCIDs and fills planes", () => {
    const rows = generateRows(pattern("E-{scid}"), 5, 501, { firstPlane: 11, perPlane: 2 });
    expect(rows.map((r) => [r.name, r.plane, r.slot])).toEqual([
      ["E-501", 11, 1],
      ["E-502", 11, 2],
      ["E-503", 12, 1],
      ["E-504", 12, 2],
      ["E-505", 13, 1],
    ]);
    expect(rangeLabel(rows.slice(3))).toBe("E-504 to E-505");
  });

  it("proposes the SCID the server says is next, else the first", () => {
    expect(nextFreeScid(null)).toBe(1);
    expect(nextFreeScid({ next: 501, inUse: [500] })).toBe(501);
  });

  it("finds clashes within the batch and against the SCIDs in use (names are the server's)", () => {
    const rows = generateRows(pattern("E-{n}"), 3, 499, null);
    const report = checkClashes(rows, [501]);
    expect(report.clashCount).toBe(1);
    expect(report.rows[2]?.problems).toContain("SCID 501 is already used in this mission");
    expect(report.rows[0]?.problems).toEqual([]);
    expect(report.missingNorad).toBe(3);
  });

  it("does not count a repeated name as a clash: the server's dry run warns (QA-5004)", () => {
    const parsed = parseCsv("name,scid\nA,1\na,2\n");
    if (!parsed.ok) throw new Error(parsed.message);
    const report = checkClashes(
      manifestRows(readRows(parsed.header, parsed.rows, guessMapping(parsed.header))),
    );
    expect(report.clashCount).toBe(0);
    expect(report.rows.map((r) => r.problems)).toEqual([[], []]);
  });

  it("flags duplicate rows inside a manifest", () => {
    const parsed = parseCsv("name,scid\nA,1\nA,1\n");
    if (!parsed.ok) throw new Error(parsed.message);
    const report = checkClashes(
      manifestRows(readRows(parsed.header, parsed.rows, guessMapping(parsed.header))),
    );
    expect(report.clashCount).toBe(2);
  });
});

describe("S9 (#313, U20): the server's SCIDs", () => {
  const proposed = (name: string, scid: number): ProposedSpacecraft => ({
    key: name,
    name,
    scid,
    norad: null,
    plane: null,
    slot: null,
    profileName: null,
    problems: [],
  });
  const server = (next: number | null, inUse: readonly number[]) => ({ next, inUse });
  it("suggests the server's next free SCID, null when none is free; the first without it", () => {
    expect(nextFreeScid(server(3, [1, 2, 7]))).toBe(3);
    expect(nextFreeScid(server(null, [7]))).toBeNull();
    expect(nextFreeScid(null)).toBe(1);
  });

  it("flags a SCID the server says is in use (active, archived or staged)", () => {
    const rows = [proposed("NEW-5", 5), proposed("NEW-7", 7), proposed("NEW-9", 9)];
    const report = checkClashes(rows, [5, 7]);
    expect(report.rows.map((r) => r.problems)).toEqual([
      ["SCID 5 is already used in this mission"],
      ["SCID 7 is already used in this mission"],
      [],
    ]);
    expect(report.clashCount).toBe(2);
  });
});

describe("S9 follow-up (#313, mms-ux)", () => {
  it("says why First SCID is empty when the server has none free from 1 to 1023", () => {
    expect(scidStartHint({ next: null, inUse: [] }, "—")).toBe(
      "Every SCID from 1 to 1023 is taken in this mission, so new spacecraft need one freed first.",
    );
    expect(scidStartHint({ next: 5, inUse: [] }, "9")).toBe(
      "Last SCID 9 · prefilled with the next free SCID",
    );
    expect(scidStartHint(null, "9")).toBe("Last SCID 9 · prefilled with the next free SCID");
  });
});

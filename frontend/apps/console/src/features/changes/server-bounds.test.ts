import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api/decode.ts";
import { compareReader } from "./api/compare.ts";
import { rollbackReader } from "./api/rollback.ts";
import { previewReader } from "./preview.ts";
import { revisionPageReader } from "./shapes.ts";
import { verifierGroupReader } from "../commands/groups/api/preflight.ts";
import { commandDetail } from "../commands/api.ts";

/**
 * QA-12701 (R130): every list a change set, its preview and a rollback derive from is bounded by
 * the server (`Cadence.Fleet.ChangeSets.Limits`: 1,000 ops per set, 500 leaf paths per document,
 * 1,000 ledger entries per rollback, 50 keeps per effect; 64 verifiers per command). A reader is
 * strict at exactly that bound: the bound reads, one more is a malformed read, never a cut.
 */
const SET = 1_000;
const FIELDS = 1_000;
const ITEMS = 10_000;
const list = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));
const ok = (r: { ok: boolean }) => r.ok;

const field = (i: number) => ({ path: `p${i}`, before: 1, after: 2 });
const diff = (i: number, fields = 1) => ({
  kind: "ground_station",
  entity_id: `g${i}`,
  action: "update",
  fields: list(fields, field),
});
const effect = (i: number, keeps = 0) => ({
  op_id: `o${i}`,
  changes: 1,
  keeps: list(keeps, (k) => ({
    spacecraft: { id: `s${k}`, name: `S${k}` },
    reason: "r",
    code: "catalog_override",
  })),
  keeps_total: keeps,
  keeps_by_code: keeps === 0 ? {} : { catalog_override: keeps },
});
const item = (i: number) => ({ kind: "ground_station", entity_id: `g${i}`, reason: "scid_taken" });
const preview = (over: Record<string, unknown> = {}) => ({
  verdict: "go",
  outcome: null,
  diffs: [],
  checks: [],
  effects: [],
  ...over,
});

describe("QA-12701: the preview is read whole up to the server's bound", () => {
  it("diffs: 1,000 (one per op) read, 1,001 fail", () => {
    expect(ok(decode(previewReader, preview({ diffs: list(SET, (i) => diff(i)) })))).toBe(true);
    expect(ok(decode(previewReader, preview({ diffs: list(SET + 1, (i) => diff(i)) })))).toBe(
      false,
    );
  });

  it("a diff's fields: 1,000 (the union of two 500-path documents) read, 1,001 fail", () => {
    expect(ok(decode(previewReader, preview({ diffs: [diff(0, FIELDS)] })))).toBe(true);
    expect(ok(decode(previewReader, preview({ diffs: [diff(0, FIELDS + 1)] })))).toBe(false);
  });

  it("effects: 1,000 read, 1,001 fail", () => {
    expect(ok(decode(previewReader, preview({ effects: list(SET, (i) => effect(i)) })))).toBe(true);
    expect(ok(decode(previewReader, preview({ effects: list(SET + 1, (i) => effect(i)) })))).toBe(
      false,
    );
  });

  it("a check's items: 10,000 (at most 10 per op) read, 10,001 fail", () => {
    const checks = (n: number) => [{ key: "conflicts", verdict: "no_go", items: list(n, item) }];
    expect(ok(decode(previewReader, preview({ checks: checks(ITEMS) })))).toBe(true);
    expect(ok(decode(previewReader, preview({ checks: checks(ITEMS + 1) })))).toBe(false);
  });

  it("keeps: a sample of 50 with the total and the counts by code; 51 fail", () => {
    const r = decode(
      previewReader,
      preview({
        effects: [{ ...effect(0, 50), keeps_total: 312, keeps_by_code: { catalog_override: 312 } }],
      }),
    );
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.value.effects[0]?.keeps).toHaveLength(50);
      expect(r.value.effects[0]?.keeps_total).toBe(312);
      expect(r.value.effects[0]?.keeps_by_code).toEqual({ catalog_override: 312 });
    }
    expect(ok(decode(previewReader, preview({ effects: [effect(0, 51)] })))).toBe(false);
  });

  it("an effect without its keep counts is not read", () => {
    const { keeps_total: _t, keeps_by_code: _c, ...bare } = effect(0);
    expect(ok(decode(previewReader, preview({ effects: [bare] })))).toBe(false);
  });
});

describe("QA-12701: a rollback is read whole up to 1,000 ledger entries", () => {
  const rollback = (n: number) => ({
    target: 1,
    head: n + 1,
    reverts: list(n, (i) => i + 2),
    summary: "Roll back to r1",
    ops: list(n, (i) => ({ kind: "ground_station", entity_id: `g${i}`, action: "update" })),
    outside: list(n, (i) => ({ kind: "ground_station", entity_id: `g${i}` })),
    preview: null,
  });
  it("reverts, ops and outside: 1,000 read, 1,001 fail", () => {
    expect(ok(decode(rollbackReader, rollback(1_000)))).toBe(true);
    expect(ok(decode(rollbackReader, rollback(1_001)))).toBe(false);
  });
});

describe("QA-12701: a compared or revision entry's fields are at most 1,000", () => {
  const entry = (fields: number) => ({
    kind: "ground_station",
    entity_id: "g1",
    op: "update",
    revisions: [2],
    fields: list(fields, field),
  });
  const compare = (fields: number) => ({
    from: 1,
    to: 2,
    entries: [entry(fields)],
    entry_total: 1,
    next_after: null,
  });
  it("compare entry: 1,000 read, 1,001 fail", () => {
    expect(ok(decode(compareReader, compare(FIELDS)))).toBe(true);
    expect(ok(decode(compareReader, compare(FIELDS + 1)))).toBe(false);
  });
  it("revision entry reader: 1,000 read, 1,001 fail", () => {
    const page = (fields: number) => ({
      revision: 2,
      kind: "change_set",
      live: false,
      applied_at: "2026-11-08T02:29:00Z",
      applied_by: { kind: "user", id: "u1", name: "Mira K." },
      reason: null,
      summary: null,
      entry_count: 1,
      change_set_id: null,
      rolls_back_to: null,
      approvals: [],
      entries: [
        {
          revision: 2,
          kind: "ground_station",
          entity_id: "g1",
          op: "update",
          paths: [],
          fields: list(fields, field),
        },
      ],
      entry_total: 1,
      next_after: null,
    });
    expect(ok(decode(revisionPageReader, page(FIELDS)))).toBe(true);
    expect(ok(decode(revisionPageReader, page(FIELDS + 1)))).toBe(false);
  });
});

describe("QA-12701: a command has at most 64 verifiers", () => {
  const verifiers = (n: number) =>
    list(n, (i) => ({ id: `v${i}`, name: `V${i}`, phase: "completion", timeout_ms: null }));
  it("the preflight group reads 64, not 65", () => {
    const group = (n: number) => ({
      verifiers: verifiers(n),
      catalog_revisions: [],
      spacecraft_ids: [],
    });
    expect(ok(decode(verifierGroupReader, group(64)))).toBe(true);
    expect(ok(decode(verifierGroupReader, group(65)))).toBe(false);
  });
  it("the command detail reads 64, not 65", () => {
    const base = {
      id: "c1",
      name: "SET_MODE",
      display_name: null,
      description: null,
      subsystem: null,
      group: null,
      significance: null,
      critical: false,
      hazardous: false,
      second_go_required: false,
      argument_count: 0,
      opcode_json: null,
      apid: null,
      release_policy_hint: null,
      arguments: [],
    };
    const r = (n: number) => decode(commandDetail, { ...base, verifiers: verifiers(n) });
    expect(r(64).ok).toBe(true);
    expect(r(65).ok).toBe(false);
  });
});

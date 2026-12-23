import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode, omittedOf } from "@/api/decode.ts";
import { compareReader } from "./api/compare.ts";
import { configStateReader } from "./shapes.ts";

afterEach(() => vi.restoreAllMocks());

const actor = { kind: "user", id: "u1", name: "Mira K." };
const head = {
  revision: 5,
  kind: "change_set",
  live: true,
  applied_at: "2026-11-08T02:29:00Z",
  applied_by: actor,
  reason: null,
  summary: null,
  entry_count: 1,
  change_set_id: null,
  rolls_back_to: null,
  approvals: [],
};
const change = (n: number) => ({
  id: `c${n}`,
  summary: `Edit ${n}`,
  author: actor,
  staged_at: "2026-11-08T14:02:00Z",
  source: { surface: "stations" },
  state: "staged",
  ops: [
    {
      id: `o${n}`,
      kind: "ground_station",
      entity_id: `g${n}`,
      action: "update",
      paths: ["a"],
      payload: 1,
    },
  ],
});
const set = (count: number) => ({
  id: "cs5",
  version: 1,
  state: "open",
  base_revision: 5,
  opened_at: "2026-11-08T14:02:00Z",
  opened_by: actor,
  staged_count: count,
  op_count: count,
  op_limit: 1_000,
  changes: Array.from({ length: count }, (_, n) => change(n)),
  withdrawn: [],
  authors: [actor],
  submitted_by: null,
  submitted_at: null,
  reason: null,
  approval_required: null,
  reviews: [],
  failure: null,
  applied_revision: null,
});

describe("QA-2416: the staged set and the comparison past their caps", () => {
  it("reads a set with more staged changes than the display cap, and says how many are left out", () => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
    const r = decode(configStateReader, { head, change_set: set(503), permissions: [] });
    expect(r.ok ? "" : r.error.message).toBe("");
    if (r.ok && r.value.change_set) {
      expect(r.value.change_set.staged_count).toBe(503);
      expect(r.value.change_set.changes).toHaveLength(500);
      expect(omittedOf(r.value.change_set.changes)).toBe(3);
    }
  });

  it("still refuses a count that matches neither the changes shown nor those left out", () => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
    const bad = { ...set(503), staged_count: 700 };
    expect(decode(configStateReader, { head, change_set: bad, permissions: [] }).ok).toBe(false);
  });

  it("reads an entity touched by more revisions than the cap, keeping the newest", () => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
    const revisions = Array.from({ length: 1_005 }, (_, n) => n + 1);
    const r = decode(compareReader, {
      from: 1,
      to: 1_005,
      entries: [{ kind: "ground_station", entity_id: "g1", op: "update", revisions, fields: [] }],
      entry_total: 1,
      next_after: null,
    });
    expect(r.ok ? "" : r.error.message).toBe("");
    if (r.ok) {
      const kept = r.value.entries[0]?.revisions ?? [];
      expect(kept).toHaveLength(1_000);
      expect(kept.at(-1)).toBe(1_005);
    }
  });
});

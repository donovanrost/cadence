import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode, omittedOf } from "@/api/decode.ts";
import { artifactReader, importRunReader, rolloutReader } from "./api/index.ts";
import { comparisonReader } from "./approval/api.ts";

afterEach(() => vi.restoreAllMocks());
const quiet = () => vi.spyOn(console, "warn").mockImplementation(() => {});
const many = <T>(n: number, make: (i: number) => T) => Array.from({ length: n }, (_, i) => make(i));
/** The message of a failed read, "" when it read (a clear failure line if the cap is the cause). */
const why = (r: { ok: boolean; error?: { message: string } }) =>
  r.ok ? "" : (r.error?.message ?? "failed");

describe("catalog lists that grow with history or fleet, past their caps (QA-2416)", () => {
  it("an import run keeps its first diagnostics and counts the rest", () => {
    quiet();
    const diagnostics = many(20_003, (n) => ({
      severity: "info",
      code: "x",
      message: `m${n}`,
      path: null,
    }));
    const r = decode(importRunReader, {
      id: "run1",
      status: "succeeded",
      started_at: "2026-11-10T10:00:00Z",
      completed_at: null,
      file: { name: "f.xtce", format_label: "XTCE", size_bytes: null },
      failure_reason: null,
      declaration_count: 1,
      diagnostics,
      revision: null,
      base_revision: null,
      diff: null,
      permissions: [],
    });
    expect(why(r)).toBe("");
    if (r.ok) {
      expect(r.value.diagnostics).toHaveLength(20_000);
      expect(omittedOf(r.value.diagnostics)).toBe(3);
    }
  });

  it("a rollout keeps its first profiles and counts the rest", () => {
    quiet();
    const ref = { id: "rev", number: 3, label: null };
    const profiles = many(1_002, (n) => ({
      id: `p${n}`,
      name: `Profile ${n}`,
      current_revision: null,
      spacecraft_count: 1,
      on_current_version: 0,
      on_older_versions: 0,
      override_pinned: 0,
      already_on_revision: 0,
      moves_default: 0,
      moves_all: 0,
    }));
    const r = decode(rolloutReader, { revision: ref, profiles, unprofiled_count: 0 });
    expect(why(r)).toBe("");
    if (r.ok) {
      expect(r.value.profiles).toHaveLength(1_000);
      expect(omittedOf(r.value.profiles)).toBe(2);
    }
  });

  it("a source file keeps its first revisions and counts the rest", () => {
    quiet();
    const revisions = many(202, (n) => ({
      id: `r${n}`,
      number: n,
      label: null,
      imported_at: "2026-11-10T10:00:00Z",
    }));
    const r = decode(artifactReader, {
      artifact: {
        id: "art",
        file_name: "f.xtce",
        format_label: null,
        format_version: null,
        media_type: null,
        size_bytes: null,
        sha256: "ab",
        uploaded_at: "2026-11-10T10:00:00Z",
        uploaded_by: null,
        database: { id: "db", name: "Flight" },
        download_url: "/x",
      },
      revisions,
      import_runs: [],
      permissions: [],
    });
    expect(why(r)).toBe("");
    if (r.ok) {
      expect(r.value.revisions).toHaveLength(200);
      expect(omittedOf(r.value.revisions)).toBe(2);
    }
  });

  it("a comparison keeps its first failed replay cases and counts the rest", () => {
    quiet();
    const counts = { added: 0, removed: 0, changed: 0 };
    const failed_cases = many(503, (n) => ({ name: `case ${n}`, reason: null }));
    const r = decode(comparisonReader, {
      report_id: "rep",
      passed: false,
      against: null,
      replay: { status: "failed", reason: null, cases: 503, failed_cases },
      risk: "high",
      totals: counts,
      sections: [],
      affected_kinds: [],
      changed_targets: [],
      generated_at: "2026-11-10T10:00:00Z",
    });
    expect(why(r)).toBe("");
    if (r.ok) {
      expect(r.value.replay.failed_cases).toHaveLength(500);
      expect(omittedOf(r.value.replay.failed_cases)).toBe(3);
    }
  });
});

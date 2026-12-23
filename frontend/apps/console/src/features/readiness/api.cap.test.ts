import { describe, expect, it } from "vite-plus/test";
import { decode, decoders } from "@/api/index.ts";
import { areaKeys, readinessReader } from "./api.ts";

// QA-2416 (R127): findings come one per cause and per profile, so they grow with the mission's
// profiles. Past 500 the read keeps the first 500, says how many it left out, and keeps the
// server's verdict (it counts every finding, not only the ones shown).
const area = (key: string) => ({
  key,
  status: "ready",
  count: 1,
  unit: "things",
  secondary_count: null,
  secondary_unit: null,
  detail: null,
});
const finding = (i: number) => ({
  id: `routing.${i}`,
  severity: "blocker",
  cause: `routing.${i}`,
  title: `Title ${i}`,
  body: "Body.",
  affected_count: 1,
  fix: null,
});

describe("readinessReader past its findings cap", () => {
  it("reads the first 500 findings, counts the rest and keeps the server's verdict", () => {
    const r = decode(readinessReader, {
      evaluated_at: "2026-11-08T02:41:17Z",
      verdict: { blocker: 503, caution: 0, stale: 0, not_set_up: 0, optional: 0 },
      areas: areaKeys.map(area),
      findings: Array.from({ length: 503 }, (_, i) => finding(i)),
      recent_changes: null,
      permissions: [],
    });
    if (!r.ok) throw r.error;
    expect(r.value.findings).toHaveLength(500);
    expect(decoders.omittedOf(r.value.findings)).toBe(3);
    expect(r.value.verdict.blocker).toBe(503);
  });
});

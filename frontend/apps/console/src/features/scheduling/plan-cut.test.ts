import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { decoders as d } from "@/api";
import { planDetailReader } from "./api/index.ts";
import DemandPanel from "./DemandPanel.vue";
import { atRiskCount, conflictCount, planCutText } from "./plan-cut.ts";

// QA-2416 (R133): a plan's lists are cut (readers: api/plan-detail.cap.test.ts) and the server
// bounds none of them but the reasons; the plan says what it holds past the lists, and its counts
// add what was left out.
const NO_GAPS = { spacecraft_uncovered: 0, contacts_short: 0, gaps: 0 };
const rep = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));
const issue = (i: number, ids: number) => ({
  code: "station_degraded",
  snapshot_ids: rep(ids, (n) => `s-${i}-${n}`),
});
const plan = (over: Record<string, unknown> = {}) =>
  planDetailReader({
    id: "p",
    version: 1,
    state: "draft",
    window: { from: null, to: null },
    author: null,
    counts: { passes: 0, minutes: 0, conflicts: 0, unsatisfied: 0 },
    ready_to_approve: false,
    updated_at: "2026-11-10T10:00:00Z",
    passes: [],
    passes_page: { total: 0, offset: 0, limit: 500 },
    demand: { rule_met: 0, rule_total: 0, coverage: NO_GAPS, spacecraft: [], rules: [] },
    unmet: [],
    conflicts: [],
    ...over,
  });

describe("a plan whose lists were cut", () => {
  it("says nothing for a whole plan", () => {
    expect(planCutText(plan())).toBeNull();
  });

  it("names the lists that hold more than the console lists", () => {
    const text = planCutText(
      plan({
        conflicts: rep(5_002, (i) => issue(i, 1)),
        unmet: [
          {
            requirement_id: "r1",
            requirement_version: 1,
            spacecraft_id: null,
            why: rep(1_003, (i) => `code_${i}`),
          },
        ],
        chain: rep(103, (i) => ({ id: `p-${i}`, version: 1 })),
      }),
    );
    expect(text).toContain("5,002 conflicts");
    expect(text).toContain("103 plans in the repair chain");
    expect(text).toContain("3 reasons past the first of each requirement");
  });

  it("counts the conflicts and at-risk passes it left out", () => {
    const read = plan({
      conflicts: rep(5_002, (i) => issue(i, 1)),
      at_risk: [issue(0, 5_004), ...rep(5_001, (i) => issue(i + 1, 1))],
    });
    expect(read.conflicts).toHaveLength(5_000);
    expect(conflictCount(read)).toBe(5_002);
    expect(d.omittedOf(read.at_risk)).toBe(2);
    // 5,004 ids in the first entry, one in each of 4,999 more, and one for each of the 2 entries cut.
    expect(atRiskCount(read)).toBe(5_004 + 4_999 + 2);
  });

  it("is drawn in the Demand panel", () => {
    const read = plan({ conflicts: rep(5_002, (i) => issue(i, 1)) });
    const w = mount(DemandPanel, {
      props: { plan: read, nameOf: () => null, focused: null, day: "2026-11-10" },
    });
    expect(w.text()).toContain("The plan holds more than is listed here: 5,002 conflicts in all.");
  });
});

import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import ChangesPanel from "@/features/replan/ChangesPanel.vue";
import { decoders as d } from "@/api";
import { repairDiffReader } from "./api/plan-actions.ts";
import { planDetailReader } from "./api/index.ts";
import { supersededReader } from "./api/plans.ts";
import { planHistoryReader, historyLines } from "./plan-history.ts";
import { capLines, startEstimateReader } from "./start-limit.ts";
import SupersededCallout from "./SupersededCallout.vue";

// QA-2416 (R133): the lists a repair, a history decision, a start estimate and a superseded draft
// carry are cut with no server bound (readers: the *.cap.test.ts files); each says so where it is drawn.
const rep = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));
const at = "2026-12-18T09:00:00Z";

describe("a plan history decision with more gaps than the console lists", () => {
  const row = (i: number) => ({ requirement_id: `r-${i}`, reason: "ok" });
  const read = planHistoryReader({
    plan_id: "p",
    latest_version: 1,
    versions: [],
    decisions: [
      {
        kind: "submitted",
        version: 1,
        round: 1,
        actor: null,
        at,
        text: null,
        unchanged: false,
        acknowledgements: rep(2_003, row),
        exceptions: [],
        automation_grant_id: null,
      },
    ],
    truncated: false,
  });
  it("counts every gap and names how many are not listed", () => {
    const [line] = historyLines(read, new Date(at));
    expect(line?.line).toContain("2,003 gaps accepted");
    expect(line?.detailsLabel).toBe("Show 2,003");
    expect(line?.details.at(-1)?.text).toBe("and 3 more gaps are not listed here");
  });
});

describe("a start estimate with more capped templates than the console lists", () => {
  it("says how many more stop at their limit", () => {
    const estimate = startEstimateReader({
      count: 1,
      limit: 2,
      capped: rep(503, (i) => ({
        template: { id: `t-${i}`, name: `T${i}` },
        limit: 8,
        last_at: at,
      })),
    });
    expect(d.omittedOf(estimate.capped ?? [])).toBe(3);
    expect(capLines(estimate).at(-1)).toBe("3 more templates stop at their limit too.");
  });
});

describe("a superseded draft with more changes than the console lists", () => {
  it("says how many more changes there are", () => {
    const superseded = supersededReader({
      at,
      by: null,
      reason: "template_changed",
      changes: rep(503, (i) => ({
        kind: "template",
        id: `t-${i}`,
        name: null,
        from_version: 1,
        to_version: 2,
      })),
    });
    if (superseded === null) throw new Error("no superseded");
    const w = mount(SupersededCallout, { props: { superseded } });
    expect(w.text()).toContain("and 3 more changes");
  });
});

describe("a repair with more passes than the console lists", () => {
  const station = { ref: "KIR", id: "gs-kir", code: "KIR", name: "Kiruna" };
  const pass = (i: number) => ({
    snapshot_id: `s-${i}`,
    spacecraft_id: "sc-1",
    station,
    starts_at: at,
    ends_at: "2026-12-18T09:10:00Z",
  });
  const diff = repairDiffReader({
    kept: [],
    moved: rep(5_003, (i) => ({ spacecraft_id: "sc-1", from: pass(i), to: pass(i), offset_s: 60 })),
    dropped: [],
    added: [],
    totals: {},
  });
  const plan = planDetailReader({
    id: "p",
    version: 1,
    state: "draft",
    window: { from: null, to: null },
    author: null,
    counts: { passes: 0, minutes: 0, conflicts: 0, unsatisfied: 0 },
    ready_to_approve: false,
    updated_at: at,
    passes: [],
    passes_page: { total: 0, offset: 0, limit: 500 },
    demand: {
      rule_met: 0,
      rule_total: 0,
      coverage: { spacecraft_uncovered: 0, contacts_short: 0, gaps: 0 },
      spacecraft: [],
      rules: [],
    },
    unmet: [],
    conflicts: [],
  });
  it("counts every move, not the first 5,000", () => {
    const w = mount(ChangesPanel, {
      props: { diff, plan, nameOf: () => null, bookings: [] },
    });
    expect(w.text()).toContain("5,003 passes moved");
    expect(w.text()).toContain("Showing 8 of 5,003 moves");
    expect(w.text()).toContain("The server sent more passes than this list holds");
  });
});

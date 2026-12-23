import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { markRaw } from "vue";
import { alternativesReader } from "./api/index.ts";
import AlternativesList from "./AlternativesList.vue";

/** QA-2416 (R127): a list the reader cut says so on screen, never reads as the whole. */
const alt = (i: number) => ({
  snapshot_id: `s-${i}`,
  requirement_id: null,
  station: { ref: "KIR", id: "gs-kir", code: "KIR", name: "Kiruna" },
  starts_at: `2026-12-18T${String(8 + (i % 10)).padStart(2, "0")}:00:00Z`,
  ends_at: `2026-12-18T${String(8 + (i % 10)).padStart(2, "0")}:10:00Z`,
  synthetic: false,
  max_elevation_deg: null,
  elevation_source: null,
  predicted_pass_id: null,
  tca: null,
  no_predicted_pass: null,
  effect: { rule_met_after: true, contacts_after: { have: 1, need: 1 }, clashes_with: [] },
});
// The screens hold the state in a shallowRef; markRaw keeps the test's props from deep-wrapping it.
const state = (n: number) =>
  markRaw({
    status: "ready" as const,
    receivedAt: new Date(),
    value: alternativesReader({
      plan_id: "p",
      version: 1,
      spacecraft_id: "sc-1",
      rule_met: true,
      contacts: { have: 1, need: 1 },
      alternatives: Array.from({ length: n }, (_, i) => alt(i)),
    }),
  });

describe("AlternativesList past the reader's cap", () => {
  it("says how many windows are not listed", () => {
    const w = mount(AlternativesList, {
      props: { state: state(2_003), editable: false, busy: false, name: "EARENDIL-1" },
    });
    expect(w.get("[role=status]").text()).toContain("Showing the first 2,000 of 2,003 windows");
  });
  it("says nothing for a list read whole", () => {
    const w = mount(AlternativesList, {
      props: { state: state(3), editable: false, busy: false, name: "EARENDIL-1" },
    });
    expect(w.find("[role=status]").exists()).toBe(false);
  });
});

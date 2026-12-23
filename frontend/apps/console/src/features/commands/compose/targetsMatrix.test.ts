import { mount, RouterLinkStub } from "@vue/test-utils";
import { describe, expect, it, vi } from "vite-plus/test";
import type { FleetLayout } from "@/features/fleet/index.ts";
import { cutLayoutOf, layoutOf, spacecraftRow } from "@/features/fleet/fixtures.test-support.ts";
import TargetsPanel from "./TargetsPanel.vue";
import { EMPTY_QUERY, type TargetQuery } from "./targets.ts";

vi.mock("@/features/fleet/index.ts", async (original) => ({
  ...(await original<typeof import("@/features/fleet/index.ts")>()),
  SpacecraftPicker: { template: "<span />" },
}));

/**
 * R66 (QA-5007): Compose targets from the fleet matrix again, over the compact layout. A cell adds or
 * removes an explicit target (the approver sees ids, DEC-ORCH-14); a plane's label picks the plane chip,
 * which `GET /fleet/ids` resolves. The matrix is read only when it is opened.
 */
const rows = Array.from({ length: 6 }, (_, i) => spacecraftRow(i + 1, { plane: i < 3 ? 1 : 2 }));
const layout = { observed_at: "2026-11-08T02:41:17Z", rows: rows.map(layoutOf) };
const idOf = (scid: number) => rows[scid - 1]?.id ?? "";

function panel(query: TargetQuery, ids: readonly string[] = [], shown: FleetLayout = layout) {
  return mount(TargetsPanel, {
    props: {
      query,
      targets: [],
      left: [],
      truncated: false,
      planes: [1, 2],
      profiles: [],
      rowOf: () => null,
      matrix: {
        layout: { status: "ready", value: shown, receivedAt: new Date() },
        ids: new Set(ids),
      },
    },
    global: { stubs: { RouterLink: RouterLinkStub } },
    attachTo: document.body,
  });
}
const cell = (w: ReturnType<typeof panel>, scid: number) => w.get(`[data-sc="${idOf(scid)}"]`);
const changes = (w: ReturnType<typeof panel>) =>
  (w.emitted("change") ?? []).map(([q]) => q as TargetQuery);

describe("Compose's target matrix", () => {
  it("asks for the layout when it is opened, and not before", async () => {
    const w = panel(EMPTY_QUERY);
    expect(w.emitted("matrix")).toBeUndefined();
    const details = w.findAll("details")[0];
    if (!details) throw new Error("no matrix");
    details.element.setAttribute("open", "");
    await details.trigger("toggle");
    // jsdom fires `toggle` itself and the test fires it once more: any is enough.
    expect(w.emitted("matrix")?.length).toBeGreaterThan(0);
    w.unmount();
  });

  it("draws a cell per spacecraft, filled where the query names it and empty elsewhere", () => {
    const w = panel({ ...EMPTY_QUERY, plane: 2 }, [idOf(4), idOf(5), idOf(6)]);
    expect(w.findAll("[data-sc]")).toHaveLength(6);
    const filled = w.findAll("[data-sc]").filter((c) => c.classes().includes("bg-readout"));
    expect(filled.map((c) => c.attributes("data-sc"))).toEqual([idOf(4), idOf(5), idOf(6)]);
    expect(cell(w, 1).classes()).toContain("bg-cell-empty");
    w.unmount();
  });

  it("a click adds the spacecraft as an explicit target, and a second click removes it", async () => {
    const w = panel(EMPTY_QUERY);
    await cell(w, 2).trigger("click");
    expect(changes(w).at(-1)?.explicit).toEqual([idOf(2)]);
    w.unmount();
    const added = panel({ ...EMPTY_QUERY, explicit: [idOf(2), idOf(5)] }, [idOf(2), idOf(5)]);
    await cell(added, 2).trigger("click");
    expect(changes(added).at(-1)?.explicit).toEqual([idOf(5)]);
    added.unmount();
  });

  it("a plane's label picks that plane's chip, and again clears it", async () => {
    const w = panel(EMPTY_QUERY);
    const label = w.findAll("span").find((s) => s.text() === "P02");
    if (!label) throw new Error("no plane label");
    await label.trigger("click");
    expect(changes(w).at(-1)?.plane).toBe(2);
    w.unmount();
    const picked = panel({ ...EMPTY_QUERY, plane: 2 });
    const again = picked.findAll("span").find((s) => s.text() === "P02");
    await again?.trigger("click");
    expect(changes(picked).at(-1)?.plane).toBeNull();
    picked.unmount();
  });

  it("says the first 20,000 of 20,003 spacecraft when the layout was cut (QA-2416)", async () => {
    const w = panel(EMPTY_QUERY, [], await cutLayoutOf(3));
    expect(w.text()).toContain("Showing the first 20,000 of 20,003 spacecraft.");
    w.unmount();
  });
});

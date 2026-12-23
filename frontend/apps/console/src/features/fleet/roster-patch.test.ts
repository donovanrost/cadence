import { computed, shallowRef } from "vue";
import { describe, expect, it } from "vite-plus/test";
import { spacecraftId } from "@/api/index.ts";
import type { FleetLayout, FleetPage } from "./api.ts";
import { fleetOf, layoutOf, matchedCountsOf, spacecraftRow } from "./fixtures.test-support.ts";
import type { FleetPush } from "./live.ts";
import { layoutMatrix } from "./matrix.ts";
import { patchLayout, patchPage } from "./roster-patch.ts";

const rows = [spacecraftRow(1), spacecraftRow(2), spacecraftRow(3)];
const layout: FleetLayout = { observed_at: "2026-11-08T02:41:17Z", rows: rows.map(layoutOf) };
const page: FleetPage = {
  ...fleetOf(rows),
  matched: 3,
  matchedCounts: matchedCountsOf(rows),
  nextCursor: null,
};

function push(over: Partial<FleetPush> = {}): FleetPush {
  const { spacecraft: _rows, ...envelope } = fleetOf(rows);
  return {
    ...envelope,
    seq: 2,
    full: false,
    layout: [],
    heard: {},
    removed: [],
    ...over,
  };
}

describe("patchLayout (the push, by spacecraft id)", () => {
  it("replaces the rows a delta lists, keeps the rest, and asks for a page read when a state moved", () => {
    const critical = layoutOf(spacecraftRow(2, { state: "critical" }));
    const patched = patchLayout(layout, push({ layout: [critical] }));
    expect(patched.layout.rows.map((r) => r.state)).toEqual(["nominal", "critical", "nominal"]);
    expect(patched.material).toBe(true);
    // The untouched rows are the same objects: nothing re-renders for them.
    expect(patched.layout.rows[0]).toBe(layout.rows[0]);
  });

  it("does not ask for a page read when only contact moved, or for a heartbeat", () => {
    const inContact = layoutOf(spacecraftRow(1, { in_contact: true }));
    const moved = patchLayout(layout, push({ layout: [inContact] }));
    expect(moved.layout.rows[0]?.in_contact).toBe(true);
    expect(moved.material).toBe(false);
    expect(patchLayout(layout, push()).material).toBe(false);
  });

  it("adds a spacecraft it has not seen, drops removed ones, both worth a page read", () => {
    const added = patchLayout(layout, push({ layout: [layoutOf(spacecraftRow(4))] }));
    expect(added.layout.rows).toHaveLength(4);
    expect(added.material).toBe(true);
    const removed = patchLayout(
      layout,
      push({ removed: [spacecraftId("spacecraft-earendil-002")] }),
    );
    expect(removed.layout.rows.map((r) => r.scid)).toEqual([1, 3]);
    expect(removed.material).toBe(true);
  });

  it("a snapshot at seq 1 replaces the roster after a longer stream: rows it omits are dropped", () => {
    const fresh = [spacecraftRow(2, { state: "critical" }), spacecraftRow(4)].map(layoutOf);
    const patched = patchLayout(layout, push({ seq: 1, full: true, layout: fresh }));
    expect(patched.layout.rows.map((r) => r.id)).toEqual(fresh.map((r) => r.id));
    expect(patched.material).toBe(true);
  });

  it("a snapshot replaces every row", () => {
    const snapshot = patchLayout(
      layout,
      push({
        full: true,
        seq: 1,
        layout: [layoutOf(spacecraftRow(1)), layoutOf(spacecraftRow(9))],
      }),
    );
    expect(snapshot.layout.rows.map((r) => r.scid)).toEqual([1, 9]);
    expect(snapshot.material).toBe(true);
  });
});

describe("a layout row's profile and worst point (R66)", () => {
  const worst = (point_name: string) => ({
    point_name,
    source: "catalog_monitoring" as const,
    evaluated_at: null,
  });

  it("replaces a row whose profile or worst point changed, and keeps one whose receipt moved", () => {
    const base = layoutOf(spacecraftRow(1));
    const held: FleetLayout = { observed_at: layout.observed_at, rows: [base] };
    const reprofiled = patchLayout(held, push({ layout: [{ ...base, profile_id: "profile-2" }] }));
    expect(reprofiled.layout.rows[0]?.profile_id).toBe("profile-2");
    expect(reprofiled.material).toBe(false);
    const alarmed = patchLayout(held, push({ layout: [{ ...base, worst_point: worst("VBAT") }] }));
    expect(alarmed.layout.rows[0]?.worst_point?.point_name).toBe("VBAT");
    // A receipt is the push's `heard`; the row is not copied for it (QA-2404).
    const heard = patchLayout(
      held,
      push({ layout: [{ ...base, last_received_at: "2026-11-08T02:50:00Z" }] }),
    );
    expect(heard.layout.rows).toBe(held.rows);
  });
});

describe("patchPage (the envelope and what the push says of the rows held)", () => {
  it("takes the counts and the receipts, and the contact flag, and keeps every row's body", () => {
    const counts = { ...page.counts, critical: 1, nominal: 2 };
    const patched = patchPage(
      page,
      push({
        counts,
        heard: { "spacecraft-earendil-002": "2026-11-08T02:41:30Z" },
        layout: [layoutOf(spacecraftRow(3, { in_contact: true }))],
      }),
    );
    expect(patched.counts).toEqual(counts);
    expect(patched.spacecraft[1]?.last_received_at).toBe("2026-11-08T02:41:30Z");
    expect(patched.spacecraft[2]?.in_contact).toBe(true);
    expect(patched.spacecraft[0]).toBe(page.spacecraft[0]);
    expect(patched.matched).toBe(3);
    // The counts of the filter are the page's own, read with it; a push does not change them.
    expect(patched.matchedCounts).toBe(page.matchedCounts);
  });
});

describe("a push re-derives only what it changed (QA-2404)", () => {
  it("keeps the rows array for a heartbeat, a receipt and a snapshot of the same fleet", () => {
    expect(patchLayout(layout, push()).layout.rows).toBe(layout.rows);
    const same = layout.rows.map((row) => ({ ...row }));
    expect(patchLayout(layout, push({ full: true, seq: 1, layout: same })).layout.rows).toBe(
      layout.rows,
    );
    const heard = patchPage(page, push({ heard: {} }));
    expect(heard.spacecraft).toBe(page.spacecraft);
  });

  it("derives the matrix once per push that changes a row, never for one that does not", () => {
    const held = shallowRef(layout);
    let derived = 0;
    // As NowScreen and FleetMatrix read it: the rows of the layout, then what is drawn from them.
    const rowsOf = computed(() => held.value.rows);
    const matrix = computed(() => {
      derived += 1;
      return layoutMatrix(rowsOf.value);
    });
    const apply = (p: FleetPush) => {
      held.value = patchLayout(held.value, p).layout;
      return matrix.value;
    };
    apply(push());
    expect(derived).toBe(1);
    apply(push({ seq: 3 }));
    apply(push({ seq: 4 }));
    expect(derived).toBe(1);
    apply(push({ seq: 5, layout: [layoutOf(spacecraftRow(2, { state: "critical" }))] }));
    expect(derived).toBe(2);
  });
});

describe("push apply cost (client CPU on fixed data, a loaded laptop)", () => {
  for (const size of [1_000, 2_000]) {
    it(`applies a delta, a heartbeat and a snapshot at ${size} spacecraft well inside 100 ms`, () => {
      const fleet = Array.from({ length: size }, (_, i) => layoutOf(spacecraftRow(i + 1)));
      const big: FleetLayout = { observed_at: layout.observed_at, rows: fleet };
      const delta = push({
        layout: fleet.slice(0, 50).map((row) => ({ ...row, state: "caution" as const })),
      });
      // The first push on an array also indexes it (the cold cost).
      const start = performance.now();
      const afterDelta = patchLayout(big, delta).layout;
      const delta_ms = performance.now() - start;
      const beat = performance.now();
      patchLayout(afterDelta, push({ seq: 3 }));
      const beat_ms = performance.now() - beat;
      const snap = performance.now();
      patchLayout(afterDelta, push({ full: true, seq: 1, layout: fleet }));
      const snap_ms = performance.now() - snap;
      expect(delta_ms).toBeLessThan(50);
      expect(beat_ms).toBeLessThan(50);
      expect(snap_ms).toBeLessThan(100);
    });
  }
});

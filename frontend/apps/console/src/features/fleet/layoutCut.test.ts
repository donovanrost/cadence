import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode, decoders, missionId } from "@/api/index.ts";
import ConstellationPanel from "@/features/now/ConstellationPanel.vue";
import { fetchFleetLayout, type FleetLayout } from "./api.ts";
import { fakeServer, fleetOf, layoutOf, spacecraftRow } from "./fixtures.test-support.ts";
import { fleetPushReader } from "./live.ts";
import { patchLayout } from "./roster-patch.ts";

// QA-2416 (R131): the layout is the whole fleet, cut at 20,000 rows. A cut layout keeps its count
// through the pushes that patch it, and the screens that draw it say "first N of M".
afterEach(() => vi.unstubAllGlobals());
const rows = (n: number) => Array.from({ length: n }, (_, i) => layoutOf(spacecraftRow(i + 1)));

async function cutLayout(): Promise<FleetLayout> {
  const server = fakeServer({
    "/fleet/layout": { data: { observed_at: "2026-11-08T02:41:17Z", rows: rows(20_003) } },
  });
  vi.stubGlobal("fetch", server.stub);
  const read = await fetchFleetLayout(missionId("m1"));
  if (!read.ok) throw new Error(JSON.stringify(read.error));
  return read.value;
}

function push(layout: unknown[], full: boolean) {
  const { spacecraft: _rows, ...envelope } = fleetOf([spacecraftRow(1)]);
  const read = decode(fleetPushReader, {
    ...envelope,
    seq: 2,
    full,
    heard: {},
    removed: [],
    layout,
  });
  if (!read.ok) throw new Error(read.error.message);
  return read.value;
}

describe("a cut fleet layout", () => {
  it("keeps the count of the rows it left out through a push that changes a row", async () => {
    const layout = await cutLayout();
    expect(decoders.omittedOf(layout.rows)).toBe(3);
    const changed = { ...layoutOf(spacecraftRow(1)), state: "critical" };
    const patched = patchLayout(layout, push([changed], false)).layout;
    expect(patched.rows).not.toBe(layout.rows);
    expect(decoders.omittedOf(patched.rows)).toBe(3);
  });

  it("takes the count of a cut snapshot as the layout's own", async () => {
    const layout = await cutLayout();
    const patched = patchLayout(layout, push(rows(20_002), true)).layout;
    expect(decoders.omittedOf(patched.rows)).toBe(2);
  });

  it("says first 20,000 of 20,003 spacecraft over the constellation", async () => {
    const layout = await cutLayout();
    const w = mount(ConstellationPanel, {
      props: {
        state: { status: "ready", value: layout, receivedAt: new Date() },
        selectedPlane: null,
      },
    });
    await flushPromises();
    expect(w.text()).toContain("Showing the first 20,000 of 20,003 spacecraft.");
  });
});

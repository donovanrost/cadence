import { flushPromises, mount, RouterLinkStub } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode, missionId } from "@/api";
import OverridesPanel from "./OverridesPanel.vue";
import { profileDetailReader } from "./api.ts";

vi.mock("@/live", async (original) => ({
  ...(await original<typeof import("@/live")>()),
  useMissionInvalidation: () => undefined,
}));
afterEach(() => vi.unstubAllGlobals());

/** QA-2518 (R95): the profile's overrides are read a page at a time, never inside the detail read. */
const override = (i: number) => ({
  spacecraft: { id: `sc_${i}`, name: `EARENDIL-${i}`, scid: i },
  section: "framing",
  path: "frame_parameters.frame_size",
  profile_value: 1115,
  spacecraft_value: 1024,
  reason: null,
  since_revision: null,
  set_at: null,
  actor: null,
  redundant: false,
  composition: null,
});

function server(total: number, pageSize: number) {
  const asked: URL[] = [];
  vi.stubGlobal("fetch", (input: string) => {
    const url = new URL(input, "http://x");
    asked.push(url);
    const from = Number(url.searchParams.get("cursor") ?? "0");
    const to = Math.min(from + pageSize, total);
    return Promise.resolve(
      new Response(
        JSON.stringify({
          data: { overrides: Array.from({ length: to - from }, (_, i) => override(from + i + 1)) },
          meta: { total, next_cursor: to < total ? String(to) : null },
        }),
        { status: 200, headers: { "content-type": "application/json" } },
      ),
    );
  });
  return asked;
}

/** The detail read as the server sends it now: counts and no overrides array. */
const read = decode(profileDetailReader, {
  profile: {
    id: "prof_1",
    name: "Earendil",
    version: 3,
    catalog_revision: null,
    composition: null,
    protocols: {
      downlink: { value: "tm", label: "CCSDS TM" },
      uplink: { value: "tc", label: "CCSDS TC" },
      packet: { value: "space_packet", label: "CCSDS Space Packet" },
    },
    last_change: null,
  },
  inherit_count: 500,
  on_older_versions: 0,
  override_count: 250,
  sections: [],
  applications: null,
  rules: [],
  routing_model: "profile",
  versions: [],
});
if (!read.ok) throw new Error(JSON.stringify(read.error));
const detail = read.value;

describe("OverridesPanel (QA-2518)", () => {
  it("reads one page of the profile's overrides and loads the next on request", async () => {
    const asked = server(250, 100);
    const w = mount(OverridesPanel, {
      props: { missionId: missionId("m-1"), detail, canStage: false },
      global: { stubs: { RouterLink: RouterLinkStub } },
    });
    await flushPromises();
    expect(asked).toHaveLength(1);
    expect(asked[0]?.pathname).toBe("/api/v1/missions/m-1/profiles/prof_1/overrides");
    expect(asked[0]?.searchParams.get("limit")).toBe("100");
    expect(w.text()).toContain("100 of 250");
    const more = w.findAll("button").find((b) => b.text() === "Load more");
    if (!more) throw new Error("no Load more");
    await more.trigger("click");
    await flushPromises();
    expect(asked.map((u) => u.searchParams.get("cursor"))).toEqual([null, "100"]);
    expect(w.text()).toContain("200 of 250");
    w.unmount();
  });
});

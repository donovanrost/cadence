import { mount, RouterLinkStub } from "@vue/test-utils";
import { describe, expect, it, vi } from "vite-plus/test";
import { computed, ref } from "vue";
import { missionId } from "@/api/index.ts";
import { useTimelineScope } from "@/features/timeline/useTimelineScope.ts";
import * as d from "@/api/decode.ts";
import TargetsPanel from "@/features/commands/compose/TargetsPanel.vue";
import { EMPTY_QUERY } from "@/features/commands/compose/targets.ts";
import FleetFilters from "./FleetFilters.vue";
import { NO_FILTER } from "./filters.ts";

// QA-2416 (R133): the fleet's planes are cut at 10,000 with no server bound (a plane is a free
// integer in each spacecraft's metadata); every select of planes says "first N of M".
vi.mock("@/features/fleet/index.ts", async (original) => ({
  ...(await original<typeof import("@/features/fleet/index.ts")>()),
  SpacecraftPicker: { template: "<span />" },
  useFleetPlanes: () => ({ planes: ref(held.planes) }),
}));

// The reader's cut is proven in api.cap.test.ts; 10,000 options would only slow the jsdom render.
const cutPlanes = () => d.withOmitted([1, 2, 3], 4);
const SAID = "First 3 of 7 planes.";
const held = vi.hoisted(() => ({ planes: [] as readonly number[] }));

describe("a fleet with more planes than the read lists", () => {
  it("says so under the plane filter", () => {
    const w = mount(FleetFilters, {
      props: { filter: NO_FILTER, planes: cutPlanes(), profiles: [] },
    });
    expect(w.text()).toContain(SAID);
  });

  it("says nothing when every plane is listed", () => {
    const w = mount(FleetFilters, { props: { filter: NO_FILTER, planes: [1, 2], profiles: [] } });
    expect(w.text()).not.toContain("planes.");
  });

  it("says so under the Compose plane select", () => {
    const w = mount(TargetsPanel, {
      props: {
        query: EMPTY_QUERY,
        targets: [],
        left: [],
        truncated: false,
        planes: cutPlanes(),
        profiles: [],
        rowOf: () => null,
        matrix: { layout: { status: "loading" }, ids: new Set<string>() },
      },
      global: { stubs: { RouterLink: RouterLinkStub } },
    });
    expect(w.text()).toContain(SAID);
  });

  it("says so under the Timeline scope select", () => {
    held.planes = cutPlanes();
    const scope = useTimelineScope(
      computed(() => missionId("m1")),
      { query: {} } as never,
      { replace: () => Promise.resolve() } as never,
    );
    expect(scope.scopeHint.value).toBe(SAID);
  });
});

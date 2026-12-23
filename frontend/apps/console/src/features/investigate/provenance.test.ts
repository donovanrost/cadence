import { mount, RouterLinkStub } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { spacecraftRow } from "@/features/fleet/fixtures.test-support.ts";
import { episodeFixture } from "@/features/alarms/fixtures.ts";
import { MONITORING_EDITS_PENDING } from "@/features/telemetry/index.ts";
import AlarmProvenance from "./AlarmProvenance.vue";
import { centredWindow } from "./model.ts";
import { pointId as pointIdReader } from "@/api/index.ts";

const sc = spacecraftRow(312);
const detail = (o: Parameters<typeof episodeFixture>[0] = {}) => ({
  ...episodeFixture(o),
  events: [],
  events_total: 0,
  events_older_cursor: null,
  last_escalation: null,
});
const view = (episode: ReturnType<typeof detail>) =>
  mount(AlarmProvenance, {
    props: { episode, scid: sc.scid },
    global: { stubs: { RouterLink: RouterLinkStub } },
  });

describe("B1 provenance (ux U71 A7)", () => {
  it("names the ground limit, says where it's edited (no link) and links the sample that raised it", () => {
    const w = view(
      detail({
        limit_definition_id: "def-1",
        limit_definition_version: 3,
        limit_set_name: "DEFAULT",
        trigger: {
          sample_id: "s-1",
          sample_type: "telemetry_sample",
          point_id: pointIdReader("EPS.VBAT"),
          at: "2026-11-08T02:08:11Z",
          receipt_time: "2026-11-08T02:08:11.250Z",
        },
      }),
    );
    expect(w.text()).toContain("From ground limit v3 in limit set DEFAULT");
    // #669: the limits app is gone, so the limit is named, not linked (#451 brings the editor).
    expect(w.text()).toContain(MONITORING_EDITS_PENDING);
    const links = w.findAllComponents(RouterLinkStub);
    expect(links.map((l) => l.text())).toEqual(["Show the sample that raised it (02:08:11Z)"]);
    expect(links[0]?.props("to")).toMatchObject({
      params: { tab: "telemetry" },
      query: { points: "EPS.VBAT", focus: "EPS.VBAT", at: "2026-11-08T02:08:11Z" },
    });
    // ux U80: and opens the Sample aside on it, exactly (its receipt time).
    expect(links[0]?.props("to")).toMatchObject({
      query: { sample: "s-1", received: "2026-11-08T02:08:11.250Z" },
    });
  });
  it("says the catalog's limits, with no links, for catalog monitoring", () => {
    const w = view(
      detail({
        source: "catalog_monitoring",
        trigger: {
          sample_id: null,
          sample_type: null,
          point_id: pointIdReader("EPS.VBAT"),
          at: "2026-11-08T02:08:11Z",
          receipt_time: null,
        },
      }),
    );
    expect(w.text()).toContain("From the catalog's limits");
    expect(w.text()).not.toContain(MONITORING_EDITS_PENDING);
    expect(w.findAllComponents(RouterLinkStub)).toHaveLength(0);
  });
  it("centres the window on the sample, never past now", () => {
    const now = new Date("2026-11-08T12:00:00Z");
    const at = Date.parse("2026-11-08T02:00:00Z");
    expect(centredWindow("6h", at, now)).toEqual({
      from: at - 3 * 3_600_000,
      to: at + 3 * 3_600_000,
    });
    expect(centredWindow("6h", now.getTime() - 60_000, now).to).toBe(now.getTime());
  });
});

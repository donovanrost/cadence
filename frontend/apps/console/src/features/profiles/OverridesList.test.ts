import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { createMemoryHistory, createRouter } from "vue-router";
import { missionId, scid, spacecraftId } from "@/api";
import OverridesList from "./OverridesList.vue";

const router = createRouter({
  history: createMemoryHistory(),
  routes: [
    {
      path: "/spacecraft/:spacecraftId",
      name: "setup.spacecraft.one",
      component: { render: () => null },
    },
  ],
});

const held = (name: string | null, code: number | null) => ({
  spacecraft: { id: spacecraftId("sc_1"), name, scid: code === null ? null : scid(code) },
  section: "other",
  path: "catalog_revision_id",
  profile_value: "cat_3",
  spacecraft_value: "cat_4",
  reason: "canary for rev 4",
  since_revision: 9,
  set_at: null,
  actor: { kind: "user" as const, id: "u1", name: "Mira K." },
  redundant: false,
  composition: undefined,
});

describe("override rows name the spacecraft with its SCID (QA-2517)", () => {
  it("prints Name · SCID, and the name alone only while the craft has no SCID", () => {
    const w = mount(OverridesList, {
      props: {
        missionId: missionId("m-1"),
        overrides: [held("EARENDIL-312", 312), held("EARENDIL-313", null)],
        fields: [],
        canStage: false,
      },
      global: { plugins: [router] },
    });
    expect(w.findAll("a").map((a) => a.text())).toEqual([
      "EARENDIL-312 · SCID 312",
      "EARENDIL-313",
    ]);
  });
});

/** QA-2518 (R95): up to one override per craft; the list draws the rows in view, not all of them. */
describe("a profile with an override for each of 500 craft", () => {
  it("draws a window of the rows and says each one's place in the whole", () => {
    const many = Array.from({ length: 500 }, (_, i) => ({
      ...held(`EARENDIL-${i + 1}`, i + 1),
      spacecraft: { id: spacecraftId(`sc_${i}`), name: `EARENDIL-${i + 1}`, scid: scid(i + 1) },
    }));
    const w = mount(OverridesList, {
      props: { missionId: missionId("m-1"), overrides: many, fields: [], canStage: true },
      global: { plugins: [router] },
    });
    const rows = w.findAll("li");
    expect(rows.length).toBeGreaterThan(0);
    expect(rows.length).toBeLessThanOrEqual(60);
    expect(rows[0]?.attributes("aria-setsize")).toBe("500");
    w.unmount();
  });
});

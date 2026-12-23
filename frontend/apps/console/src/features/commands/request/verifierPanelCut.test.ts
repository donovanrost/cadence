import { mount } from "@vue/test-utils";
import { computed, defineComponent, h, ref } from "vue";
import { expect, it } from "vite-plus/test";
import { decode, decoders, missionId } from "@/api/index.ts";
import { seriesReader } from "../groups/api/series.ts";
import VerifierPanel from "./VerifierPanel.vue";

/** QA-13301: a group with more verifier points than the reader keeps says how many are not plotted. */
const point = (i: number) => ({
  point_id: `EPS.P${i}`,
  name: `P${i}`,
  verifier_name: `V${i}`,
  position: i,
  spacecraft_ids: ["sc-1"],
});
const PointPlot = defineComponent({ props: ["point"], setup: () => () => h("div", "plot") });

it("says 'first 50 of 53' over the point plots", () => {
  const r = decode(seriesReader, {
    verifier: null,
    point: null,
    commanded: null,
    band: null,
    window: null,
    targets: [],
    target_count: 0,
    truncated: false,
    summary: { met: 0, not_met: 0, pending: 0 },
    points: Array.from({ length: 53 }, (_, i) => point(i)),
  });
  expect(r.ok ? "" : String(r.error)).toBe("");
  if (!r.ok) return;
  const ready = ref(r.value);
  const w = mount(VerifierPanel, {
    props: {
      series: {
        ready: computed(() => ready.value),
        state: ref({ status: "ready", value: r.value }),
        refetch: () => {},
      },
      missionId: missionId("m-1"),
      groupId: "g-1",
      nameOf: (id: string) => id,
    } as never,
    global: { stubs: { VerifierPointPlot: PointPlot } },
  });
  expect(w.text()).toContain("Showing the first 50 of 53 verifier points.");
  expect(decoders.omittedOf(r.value.points ?? [])).toBe(3);
});

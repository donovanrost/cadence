import { mount, RouterLinkStub } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { pointId, scid, spacecraftId } from "@/api/index.ts";
import AlarmRowList from "./AlarmRowList.vue";
import AlarmTable from "./AlarmTable.vue";
import { episodeFixture } from "./fixtures.ts";
import type { AlarmListRow } from "./list.ts";

/** QA-5302 (R95): loaded alarm pages stay in the list; the DOM keeps a window of them. */
const rows = (n: number): AlarmListRow[] =>
  Array.from({ length: n }, (_, i) => ({
    key: `alarm_episode_${i}`,
    episode: episodeFixture({
      id: `alarm_episode_${i}`,
      spacecraft_id: spacecraftId(`sc-${i}`),
      spacecraft: {
        id: spacecraftId(`sc-${i}`),
        name: `EARENDIL-${i}`,
        scid: scid(i + 1),
        plane: null,
        in_contact: null,
        next_aos_at: null,
      },
      point: { id: pointId(`EPS.P${i}`), name: `P${i}`, unit: "V" },
    }),
    sc: null,
    limit: null,
    owner: "Unassigned",
  }));
const global = { stubs: { RouterLink: RouterLinkStub } };

describe("alarm rows (QA-5302)", () => {
  it("the table draws all of 50 episodes and a window of 500", () => {
    const at = (n: number) => {
      const w = mount(AlarmTable, { props: { rows: rows(n) }, global });
      const count = w.findAll("tbody tr:not([aria-hidden])").length;
      w.unmount();
      return count;
    };
    expect(at(50)).toBe(50);
    expect(at(500)).toBeLessThanOrEqual(60);
  });
  it("the phone list draws all of 15 episodes and a window of 500", () => {
    const at = (n: number) => {
      const w = mount(AlarmRowList, { props: { rows: rows(n) }, global });
      const count = w.findAll("li[data-row-index], li").length;
      w.unmount();
      return count;
    };
    expect(at(15)).toBe(15);
    expect(at(500)).toBeLessThanOrEqual(60);
  });
});

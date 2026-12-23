import { flushPromises, mount } from "@vue/test-utils";
import { computed } from "vue";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode, missionId } from "@/api/index.ts";
import { groupOf } from "../commands/groups/fixtures.ts";
import { unbookedSheetBody } from "../commands/groups/release.ts";
import ContactRelease from "../commands/request/ContactRelease.vue";
import { groupUplinkReader } from "./readiness.ts";

vi.mock("@/shell/index.ts", async (original) => ({
  ...(await original<typeof import("@/shell/index.ts")>()),
  useMissionScope: () => computed(() => ({ mission: { id: missionId("m-1"), name: "EARENDIL" } })),
}));
afterEach(() => {
  vi.unstubAllGlobals();
  document.body.innerHTML = "";
});

/** QA-13301, QA-13501: one named release takes 50 groups; the read says how many more are armed. */
const station = { ref: "sva", id: null, code: "SVA", name: "Svalbard A" };
const contact = (armed: number, count: number) => ({
  realized_contact_id: "rc-9",
  booked: false,
  station,
  starts_at: "2026-11-14T00:12:00Z",
  ends_at: null,
  started_by: { kind: "user", id: "user-7", name: "Mira K." },
  started_at: "2026-11-14T00:12:00Z",
  armed_group_ids: Array.from({ length: armed }, (_, i) => `grp-${i}`),
  armed_group_count: count,
});
const uplink = (c: unknown) => ({
  spacecraft: { id: "sc-1", name: "EARENDIL-001" },
  pass: null,
  next_pass: null,
  readiness: null,
  contact: c,
});

describe("armed groups past one release", () => {
  it("the reader reads the count, and refuses a list longer than the server's bound", () => {
    const ok = decode(groupUplinkReader, uplink(contact(50, 73)));
    expect(ok.ok && ok.value.contact?.armed_group_count).toBe(73);
    expect(decode(groupUplinkReader, uplink(contact(51, 51))).ok).toBe(false);
  });

  it("the danger sheet names how many are armed and how many go", () => {
    const body = unbookedSheetBody("EARENDIL-001", "SVA", null, null, 50, new Date(), 73);
    expect(body).toContain("Release 50 requests");
    expect(body).toContain("73 are armed and one release takes the first 50");
    expect(body).toContain("the other 23 stay armed");
    expect(unbookedSheetBody("EARENDIL-001", "SVA", null, null, 3, new Date())).not.toContain(
      "armed and",
    );
  });

  it("the callout says the rest stay armed", async () => {
    const w = mount(ContactRelease, {
      props: {
        group: groupOf({ uplink: uplink(contact(50, 73)) }),
        missionId: missionId("m-1"),
        canRelease: true,
      },
      attachTo: document.body,
    });
    await flushPromises();
    expect(w.text()).toContain("73 are armed for this spacecraft; one release sends the first 50");
    const whole = mount(ContactRelease, {
      props: {
        group: groupOf({ uplink: uplink(contact(3, 3)) }),
        missionId: missionId("m-1"),
        canRelease: true,
      },
    });
    expect(whole.text()).not.toContain("are armed for this spacecraft");
  });
});

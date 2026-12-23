import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { flushPromises, mount } from "@vue/test-utils";
import { missionId } from "@/api/index.ts";
import { fakeServer } from "@/features/fleet/fixtures.test-support.ts";
import PassUplinks from "./PassUplinks.vue";

vi.mock("@/live/index.ts", () => ({ useMissionInvalidation: () => undefined }));

afterEach(() => vi.unstubAllGlobals());

const waiting = (groups: unknown[]) => ({
  data: { passes: [{ reservation_id: "res-1", groups }], unplaced: [] },
  meta: { groups: groups.length, more: false },
});

async function show(answer: unknown, passId: string) {
  const s = fakeServer({ "/command-groups/waiting": answer as never });
  vi.stubGlobal("fetch", s.stub);
  const w = mount(PassUplinks, {
    props: { missionId: missionId("m-1"), passId },
    global: { stubs: { RouterLink: { template: "<a><slot /></a>" } } },
  });
  await flushPromises();
  return { w, s };
}

describe("a pass's uplink list (R80)", () => {
  it("names the groups with commands still queued for this pass, in one read", async () => {
    const { w, s } = await show(
      waiting([{ id: "g-1", title: "Low power safe", command_count: 2 }]),
      "res-1",
    );
    expect(s.asked).toHaveLength(1);
    expect(w.text()).toContain("Low power safe");
    expect(w.text()).toContain("2 cmds still queued");
  });

  it("says None queued for a pass nothing waits on", async () => {
    const { w } = await show(waiting([{ id: "g-1", title: "Other", command_count: 1 }]), "res-9");
    expect(w.text()).toContain("None queued");
  });
});

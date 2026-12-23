import { flushPromises, mount, RouterLinkStub } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId } from "@/api";
import RevisionSpacecraftPanel from "./RevisionSpacecraftPanel.vue";

vi.mock("@/live", async (original) => ({
  ...(await original<typeof import("@/live")>()),
  useMissionInvalidation: () => undefined,
}));
afterEach(() => vi.unstubAllGlobals());

/** QA-2505 (R95): the spacecraft using a revision, loaded to 500, draw a window. */
const craft = (n: number) => ({
  id: `sc-${n}`,
  name: `EARENDIL-${n}`,
  scid: n,
  uses: ["saved"],
  configuration_version: 3,
});

async function drawn(n: number) {
  vi.stubGlobal("fetch", () =>
    Promise.resolve(
      new Response(
        JSON.stringify({
          data: { spacecraft: Array.from({ length: n }, (_, i) => craft(i + 1)) },
          meta: { next_cursor: null, total: n },
        }),
        { status: 200 },
      ),
    ),
  );
  const w = mount(RevisionSpacecraftPanel, {
    props: { missionId: missionId("m-1"), catalogRevisionId: "rev-1" },
    global: { stubs: { RouterLink: RouterLinkStub } },
  });
  await flushPromises();
  const count = w.findAll("tbody tr:not([aria-hidden])").length;
  w.unmount();
  return count;
}

describe("RevisionSpacecraftPanel rows (QA-2505)", () => {
  it("draws all of 50 craft and a window of 500", async () => {
    expect(await drawn(50)).toBe(50);
    expect(await drawn(500)).toBeLessThanOrEqual(60);
  });
});

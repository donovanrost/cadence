import { flushPromises, mount, RouterLinkStub, type VueWrapper } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId } from "@/api";
import EphemerisMembers from "./EphemerisMembers.vue";

vi.mock("@/live", async (original) => ({
  ...(await original<typeof import("@/live")>()),
  useMissionInvalidation: () => undefined,
}));
afterEach(() => vi.unstubAllGlobals());

/** QA-2505 (R95): the members of a group, loaded to 500, draw a window. */
const member = (n: number) => ({
  spacecraft: { id: `sc-${n}`, name: `EARENDIL-${n}`, scid: n },
  reason: "provider_timeout",
  detail: "The provider didn't answer in time.",
  attempts: 3,
  next_retry_at: "2026-11-27T12:15:00Z",
  since: "2026-11-25T09:30:00Z",
});

/** Load more until the end, as an operator reaching the last of 500. */
async function loadAll(w: Pick<VueWrapper, "findAll">) {
  for (let i = 0; i < 30; i++) {
    const more = w.findAll("button").find((b) => /load more|more/i.test(b.text()));
    if (!more) return;
    await more.trigger("click");
    await flushPromises();
  }
}

async function drawn(n: number) {
  vi.stubGlobal("fetch", (input: string) => {
    const url = new URL(input, "http://x");
    const from = Number(url.searchParams.get("cursor") ?? "0");
    const to = Math.min(from + 50, n);
    return Promise.resolve(
      new Response(
        JSON.stringify({
          data: Array.from({ length: to - from }, (_, i) => member(from + i + 1)),
          meta: { next_cursor: to < n ? String(to) : null },
        }),
        { status: 200 },
      ),
    );
  });
  const w = mount(EphemerisMembers, {
    props: { missionId: missionId("m-1"), providerId: "prov_1", cause: "failed", reason: null },
    global: { stubs: { RouterLink: RouterLinkStub } },
  });
  await flushPromises();
  await loadAll(w);
  const count = w.findAll("tbody tr:not([aria-hidden])").length;
  w.unmount();
  return count;
}

describe("EphemerisMembers rows (QA-2505)", () => {
  it("draws all of 50 members and a window of 500", async () => {
    expect(await drawn(50)).toBe(50);
    expect(await drawn(500)).toBeLessThanOrEqual(60);
  });
});

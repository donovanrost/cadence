import { flushPromises, mount, RouterLinkStub, type VueWrapper } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { computed } from "vue";
import { missionId } from "@/api/index.ts";
import RoutingGroupRules from "./RoutingGroupRules.vue";
import type { RoutingGroup } from "./api.ts";

vi.mock("@/shell", async (original) => ({
  ...(await original<typeof import("@/shell")>()),
  useMissionScope: () => computed(() => ({ mission: { id: missionId("m-1"), name: "EARENDIL" } })),
}));
afterEach(() => vi.unstubAllGlobals());

/** QA-2505 (R95): a group's loaded rules (one page of up to 500) draw a window. */
const group = {
  transport: { id: "t-1", name: "Fairbanks downlink" },
  direction: "inbound",
  role: "primary",
  enabled_count: 500,
  disabled_count: 0,
  spacecraft_count: 500,
} as RoutingGroup;
const rule = (i: number) => ({
  id: `rr-${i}`,
  display_name: `Rule ${i}`,
  purpose: null,
  direction: "inbound",
  role: "primary",
  enabled: true,
  spacecraft: { id: `sc-${i}`, name: `CRAFT-${i}`, scid: 300 + i },
  transport: { id: "t-1", display_name: "Fairbanks downlink", version: 1 },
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
    const to = Math.min(from + 100, n);
    return Promise.resolve(
      new Response(
        JSON.stringify({
          data: {
            rules: Array.from({ length: to - from }, (_, i) => rule(from + i)),
            total: n,
            next_cursor: to < n ? String(to) : null,
          },
        }),
        { status: 200, headers: { "content-type": "application/json" } },
      ),
    );
  });
  const w = mount(RoutingGroupRules, {
    props: { group },
    global: { stubs: { RouterLink: RouterLinkStub } },
  });
  await flushPromises();
  await loadAll(w);
  const count = w.findAll("tbody tr:not([aria-hidden])").length;
  w.unmount();
  return count;
}

describe("RoutingGroupRules rows (QA-2505)", () => {
  it("draws all of 50 rules and a window of 500", async () => {
    expect(await drawn(50)).toBe(50);
    expect(await drawn(500)).toBeLessThanOrEqual(60);
  });
});

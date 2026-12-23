import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { computed } from "vue";
import { missionId } from "@/api/index.ts";
import RoutingGroupRules from "./RoutingGroupRules.vue";
import { fetchRoutingRules, RULES_PAGE_LIMIT, rulesReader, type RoutingGroup } from "./api.ts";
import { decode } from "@/api";

vi.mock("@/shell", async (original) => ({
  ...(await original<typeof import("@/shell")>()),
  useMissionScope: () => computed(() => ({ mission: { id: missionId("m-1"), name: "EARENDIL" } })),
}));

afterEach(() => vi.unstubAllGlobals());

const group = {
  transport: { id: "t-1", name: "Fairbanks downlink" },
  direction: "inbound",
  role: "primary",
  enabled_count: 3,
  disabled_count: 0,
  spacecraft_count: 3,
} as RoutingGroup;

const rule = (i: number) => ({
  id: `rr-${i}`,
  display_name: `Rule ${i}`,
  purpose: null,
  direction: "inbound",
  role: "primary",
  enabled: i !== 2,
  spacecraft: { id: `sc-${i}`, name: `CRAFT-${i}`, scid: 300 + i },
  transport: { id: "t-1", display_name: "Fairbanks downlink", version: 1 },
});

/** A server holding `total` rules of the group, `pageSize` to a page (smaller than the real one). */
function server(total: number, pageSize: number) {
  const asked: URL[] = [];
  vi.stubGlobal("fetch", (input: string) => {
    const url = new URL(input, "http://x");
    asked.push(url);
    const from = Number(url.searchParams.get("cursor") ?? "0");
    const to = Math.min(from + pageSize, total);
    return Promise.resolve(
      new Response(
        JSON.stringify({
          data: {
            rules: Array.from({ length: to - from }, (_, i) => rule(from + i)),
            total,
            next_cursor: to < total ? String(to) : null,
          },
        }),
        { status: 200, headers: { "content-type": "application/json" } },
      ),
    );
  });
  return asked;
}

describe("a routing group's rules", () => {
  it("asks the server for the group's transport, direction and role, not the whole transport", async () => {
    const asked = server(3, 2);
    await fetchRoutingRules(
      { missionId: missionId("m-1"), transportId: "t-1", direction: "inbound", role: "primary" },
      null,
      new AbortController().signal,
    );
    expect(asked).toHaveLength(1);
    expect(asked[0]?.pathname).toBe("/api/v1/missions/m-1/routing-rules");
    expect(Object.fromEntries(asked[0]?.searchParams ?? [])).toEqual({
      transport_id: "t-1",
      direction: "inbound",
      role: "primary",
      limit: String(RULES_PAGE_LIMIT),
    });
  });

  it("carries the cursor of the next page and decodes the page envelope", () => {
    const decoded = decode(rulesReader, {
      rules: [rule(0)],
      total: 5,
      next_cursor: "1",
    });
    expect(decoded.ok && decoded.value.next_cursor).toBe("1");
    expect(decode(rulesReader, { rules: [], total: 0 }).ok).toBe(false);
  });

  it("shows the first page with its total and loads the next on Load more", async () => {
    const asked = server(3, 2);
    const wrapper = mount(RoutingGroupRules, {
      props: { group },
      global: { stubs: { RouterLink: { template: "<a><slot /></a>" } } },
    });
    await flushPromises();
    expect(wrapper.text()).toContain("CRAFT-0");
    // Rule 5: Name + SCID on every target row (QA-2517).
    expect(wrapper.text()).toContain("CRAFT-0 · SCID 300");
    expect(wrapper.text()).toContain("CRAFT-1");
    expect(wrapper.text()).not.toContain("CRAFT-2");
    expect(wrapper.text()).toContain("2 of 3 rules shown");
    expect(asked[0]?.searchParams.get("direction")).toBe("inbound");
    expect(asked[0]?.searchParams.get("role")).toBe("primary");

    const more = wrapper.findAll("button").find((b) => b.text().includes("Load more"));
    await more?.trigger("click");
    await flushPromises();
    expect(asked[1]?.searchParams.get("cursor")).toBe("2");
    expect(wrapper.text()).toContain("CRAFT-2");
    expect(wrapper.text()).toContain("3 of 3 rules shown");
    expect(wrapper.text()).toContain("disabled");
  });
});

import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { computed } from "vue";
import { createMemoryHistory, createRouter, type Router } from "vue-router";
import { missionId } from "@/api/index.ts";
import ProtocolScreen from "./ProtocolScreen.vue";

const scope = vi.hoisted(() => ({ name: "EARENDIL" }));
vi.mock("@/shell/index.ts", async (original) => ({
  ...(await original<typeof import("@/shell/index.ts")>()),
  useMissionScope: () =>
    computed(() => ({
      mission: { id: missionId("m-1"), name: scope.name },
      organization: { id: "org-1", capabilities: [] },
    })),
}));
const live = vi.hoisted(() => ({ subs: [] as { resources: readonly string[]; cb: () => void }[] }));
vi.mock("@/live/index.ts", async (original) => ({
  ...(await original<typeof import("@/live/index.ts")>()),
  useMissionInvalidation: (_m: unknown, resources: readonly string[], cb: () => void) => {
    live.subs.push({ resources, cb });
  },
}));
vi.mock("@/features/fleet/index.ts", async (original) => ({
  ...(await original<typeof import("@/features/fleet/index.ts")>()),
  // The spacecraft filter searches the server; its own tests are the picker's.
  SpacecraftPicker: { template: "<span />" },
  useSpacecraftNames: () => ({ nameOf: () => null }),
}));
afterEach(() => {
  vi.unstubAllGlobals();
  live.subs.length = 0;
});

/** #1211: Telemetry › Protocol reads its findings and a page of anomalies, filters by the URL. */
const relay = { id: "ep-relay-3", label: "RELAY-3 downlink" };
const craft = (n: number) => ({ id: `sc-${n}`, name: `EARENDIL-${n}`, scid: n });
const row = (i: number) => ({
  id: `pa-${i}`,
  kind: "relay_origin_unavailable",
  cause: "partition_not_running",
  recorded_at: new Date(Date.parse("2026-11-28T19:40:00Z") - i * 60_000).toISOString(),
  evidence_id: null,
  spacecraft: craft(14),
  source_endpoint: relay,
  scid: 14,
  vcid: null,
  map_id: null,
  frame_seq: null,
  detail: { packets: 3, cause: "partition_not_running", reason: "partition_not_running" },
});

function server() {
  const asked: URL[] = [];
  vi.stubGlobal("fetch", (input: string) => {
    const url = new URL(input, "http://x");
    asked.push(url);
    if (url.pathname.endsWith("/summary"))
      return Promise.resolve(
        new Response(
          JSON.stringify({
            data: {
              from: "2026-11-27T19:45:00Z",
              to: "2026-11-28T19:45:00Z",
              groups: [
                {
                  kind: "relay_origin_unavailable",
                  cause: "partition_not_running",
                  anomalies: 4120,
                  spacecraft_count: 40,
                  spacecraft: [craft(14)],
                  source_endpoints: [relay],
                  first_seen: "2026-11-28T19:05:00Z",
                  last_seen: "2026-11-28T19:42:00Z",
                },
              ],
            },
          }),
        ),
      );
    if (url.pathname.endsWith("/protocol-anomalies")) {
      const from = Number(url.searchParams.get("cursor") ?? "0");
      const to = Math.min(from + 100, 150);
      return Promise.resolve(
        new Response(
          JSON.stringify({
            data: { anomalies: Array.from({ length: to - from }, (_, i) => row(from + i)) },
            meta: { next_cursor: to < 150 ? String(to) : null },
          }),
        ),
      );
    }
    return Promise.resolve(new Response("{}", { status: 404 }));
  });
  return asked;
}

async function screen(
  path = "/protocol",
): Promise<{ w: ReturnType<typeof mount>; router: Router }> {
  const stub = { template: "<div />" };
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      // oxlint-disable-next-line typescript/no-unsafe-assignment -- vue-tsc checks the SFC; the lint type service can't resolve .vue imports.
      { path: "/protocol", name: "ops.protocol", component: ProtocolScreen },
      { path: "/telemetry", name: "ops.telemetry", component: stub },
      { path: "/dashboards", name: "ops.dashboards", component: stub },
      { path: "/fleet/:scId/:tab?", name: "ops.spacecraft", component: stub },
    ],
  });
  await router.push(path);
  const w = mount({ template: "<RouterView />" }, { global: { plugins: [router] } });
  await flushPromises();
  return { w, router };
}

describe("Telemetry › Protocol (#1211)", () => {
  it("heads each finding with its spacecraft and span, and lists a page with Load more", async () => {
    const asked = server();
    const { w } = await screen();
    expect(w.text()).toContain(
      "Relayed packets refused · their partitions aren't running · 40 spacecraft",
    );
    expect(w.text()).toContain("Arrived on RELAY-3 downlink.");
    expect(w.text()).toContain("100 shown");
    expect(w.text()).toContain("EARENDIL-14 (SCID 14)");
    expect(w.text()).toContain("3 packets · its partition isn't running");
    await w
      .findAll("button")
      .find((b) => b.text() === "Load more")
      ?.trigger("click");
    await flushPromises();
    expect(w.text()).toContain("150 shown");
    const list = asked.filter((u) => u.pathname.endsWith("/protocol-anomalies"));
    expect(list.map((u) => u.searchParams.get("cursor"))).toEqual([null, "100"]);
    w.unmount();
  });

  it("reads its filters from the URL and sends them", async () => {
    const asked = server();
    const { w } = await screen(
      "/protocol?kind=scid_mismatch,relay_origin_unavailable,bogus&spacecraft=sc-14&window=7d",
    );
    const list = asked.find((u) => u.pathname.endsWith("/protocol-anomalies"));
    expect(list?.searchParams.get("kind")).toBe("scid_mismatch,relay_origin_unavailable");
    expect(list?.searchParams.get("spacecraft_id")).toBe("sc-14");
    const from = Date.parse(list?.searchParams.get("from") ?? "");
    expect(Date.now() - from).toBeGreaterThan(6.9 * 86_400_000);
    expect(w.text()).toContain("Clear filters");
    w.unmount();
  });

  it("reads both again when protocol anomalies are written (#1238)", async () => {
    const asked = server();
    const { w } = await screen();
    const reads = () =>
      asked.filter(
        (u) => u.pathname.endsWith("/summary") || u.pathname.endsWith("/protocol-anomalies"),
      ).length;
    expect(reads()).toBe(2);
    for (const s of live.subs) if (s.resources.includes("protocol_anomalies")) s.cb();
    await flushPromises();
    expect(reads()).toBe(4);
    w.unmount();
  });

  it("a finding's title filters the list to its kind", async () => {
    server();
    const { w, router } = await screen();
    const link = w.findAll("a").find((a) => a.text().startsWith("Relayed packets refused"));
    await link?.trigger("click");
    await flushPromises();
    expect(router.currentRoute.value.query.kind).toBe("relay_origin_unavailable");
    w.unmount();
  });
});

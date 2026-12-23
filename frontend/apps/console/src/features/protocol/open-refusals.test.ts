import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { defineComponent, h } from "vue";
import { createMemoryHistory, createRouter } from "vue-router";
import { missionId, scid, spacecraftId } from "@/api/index.ts";
import SpacecraftProtocolPanel from "./SpacecraftProtocolPanel.vue";
import { TELEMETRY_REFETCH_MS } from "./useOpenRefusals.ts";

/** Invalidations the shared read registers, by resource, with their throttle. */
const live = vi.hoisted(() => ({
  subs: [] as { resources: readonly string[]; cb: () => void; throttleMs: number | undefined }[],
}));
vi.mock("@/live/index.ts", async (original) => ({
  ...(await original<typeof import("@/live/index.ts")>()),
  useMissionInvalidation: (
    _m: unknown,
    resources: readonly string[],
    cb: () => void,
    options: { throttleMs?: number } = {},
  ) => {
    live.subs.push({ resources, cb, throttleMs: options.throttleMs });
  },
}));
afterEach(() => {
  vi.unstubAllGlobals();
  live.subs.length = 0;
});

/** #1211: Investigate's Protocol panel, and the open-refusals read it shares (invalidated, #1238). */
const relay = { id: "ep-relay-3", label: "RELAY-3 downlink" };
const refusal = (n: number, cause: string) => ({
  spacecraft: { id: `sc-${n}`, name: `EARENDIL-${n}`, scid: n },
  relay,
  since: `2026-11-28T19:0${n}:00Z`,
  last_refused_at: "2026-11-28T19:40:00Z",
  refusals: 12,
  cause,
});
const anomaly = (i: number) => ({
  id: `pa-${i}`,
  kind: "scid_mismatch",
  cause: null,
  recorded_at: "2026-11-28T19:30:00Z",
  evidence_id: null,
  spacecraft: { id: "sc-1", name: "EARENDIL-1", scid: 1 },
  source_endpoint: relay,
  scid: 1,
  vcid: null,
  map_id: null,
  frame_seq: null,
  detail: { expected_scid: 1, observed_scid: 9 },
});

function server(o: { fail?: boolean } = {}) {
  const asked: URL[] = [];
  vi.stubGlobal("fetch", (input: string) => {
    const url = new URL(input, "http://x");
    asked.push(url);
    if (url.pathname.endsWith("/open-refusals")) {
      if (o.fail) return Promise.resolve(new Response("{}", { status: 503 }));
      return Promise.resolve(
        new Response(
          JSON.stringify({
            data: {
              observed_at: "2026-11-28T19:45:00Z",
              window_s: 900,
              receipts: "ok",
              truncated: false,
              refusals: [
                refusal(1, "partition_not_running"),
                refusal(2, "partition_not_running"),
                refusal(3, "circuit_open"),
              ],
            },
          }),
        ),
      );
    }
    return Promise.resolve(
      new Response(
        JSON.stringify({
          data: {
            anomalies: Array.from(
              { length: Math.min(7, Number(url.searchParams.get("limit") ?? "100")) },
              (_, i) => anomaly(i),
            ),
          },
          meta: { next_cursor: null },
        }),
      ),
    );
  });
  return asked;
}

const panel = (sc: string) =>
  h(SpacecraftProtocolPanel, {
    missionId: missionId("m-1"),
    scid: scid(Number(sc.slice(3))),
    spacecraftId: spacecraftId(sc),
  });
function render(sc: readonly string[]) {
  const stub = { template: "<div />" };
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/", component: stub },
      { path: "/protocol", name: "ops.protocol", component: stub },
    ],
  });
  return mount(
    defineComponent(() => () => h("div", sc.map(panel))),
    {
      global: { plugins: [router] },
    },
  );
}
const refusalReads = (asked: readonly URL[]) =>
  asked.filter((u) => u.pathname.endsWith("/open-refusals")).length;

describe("Investigate's Protocol panel (#1211)", () => {
  it("shows only this craft's refusal and its newest five, asking for six", async () => {
    const asked = server();
    const w = render(["sc-3"]);
    await flushPromises();
    const list = asked.find((u) => u.pathname.endsWith("/protocol-anomalies"));
    expect(list?.searchParams.get("spacecraft_id")).toBe("scid:3");
    expect(list?.searchParams.get("limit")).toBe("6");
    expect(w.text()).toContain("Telemetry from EARENDIL-3 (SCID 3) isn't getting through");
    expect(w.text()).not.toContain("2 spacecraft");
    expect(w.findAll("li")).toHaveLength(5);
    expect(w.text()).toContain("Expected SCID 1, saw 9");
    expect(w.text()).toContain("All of them in Telemetry › Protocol");
    w.unmount();
  });

  it("says it couldn't check when the shared read fails, never that nothing is refused", async () => {
    server({ fail: true });
    const w = render(["sc-3"]);
    await flushPromises();
    expect(w.text()).toContain("Couldn't check for refused relay telemetry.");
    w.unmount();
  });
});

describe("the shared open-refusals read (#1211, #1238)", () => {
  it("is read once for every panel showing", async () => {
    const asked = server();
    const w = render(["sc-1", "sc-3"]);
    await flushPromises();
    expect(refusalReads(asked)).toBe(1);
    w.unmount();
  });

  it("refetches on protocol_anomalies, and on telemetry throttled, never on a timer", async () => {
    const asked = server();
    const w = render(["sc-3"]);
    await flushPromises();
    const anomalies = live.subs.find((s) => s.resources.includes("protocol_anomalies"));
    const telemetry = live.subs.find(
      (s) => s.resources.includes("telemetry") && s.throttleMs === TELEMETRY_REFETCH_MS,
    );
    expect(anomalies).toBeDefined();
    expect(telemetry).toBeDefined();
    anomalies?.cb();
    await flushPromises();
    expect(refusalReads(asked)).toBe(2);
    w.unmount();
  });
});

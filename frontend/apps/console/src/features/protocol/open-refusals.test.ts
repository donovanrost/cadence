import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { defineComponent, h } from "vue";
import { createMemoryHistory, createRouter } from "vue-router";
import { missionId, spacecraftId } from "@/api/index.ts";
import RelayRefusalsCallout from "./RelayRefusalsCallout.vue";
import SpacecraftProtocolPanel from "./SpacecraftProtocolPanel.vue";
import { OPEN_REFUSALS_POLL_MS } from "./useOpenRefusals.ts";

const live = vi.hoisted(() => ({ connection: { value: "live" as string } }));
vi.mock("@/live/index.ts", async (original) => {
  const { ref: vueRef } = await import("vue");
  const connection = vueRef("live");
  live.connection = connection;
  return {
    ...(await original<typeof import("@/live/index.ts")>()),
    useConnection: () => connection,
  };
});
afterEach(() => {
  vi.unstubAllGlobals();
  vi.useRealTimers();
  live.connection.value = "live";
});

/** #1211: Now's callout and Investigate's panel share one open-refusals read, polled every 30 s. */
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

function server(o: { receipts?: string; truncated?: boolean; fail?: boolean } = {}) {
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
              receipts: o.receipts ?? "ok",
              truncated: o.truncated ?? false,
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

function render(component: ReturnType<typeof defineComponent>) {
  const stub = { template: "<div />" };
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/", component: stub },
      { path: "/protocol", name: "ops.protocol", component: stub },
    ],
  });
  return mount(component, { global: { plugins: [router] } });
}
const callout = defineComponent(
  () => () => h(RelayRefusalsCallout, { missionId: missionId("m-1") }),
);
const both = defineComponent(
  () => () =>
    h("div", [
      h(RelayRefusalsCallout, { missionId: missionId("m-1") }),
      h(SpacecraftProtocolPanel, {
        missionId: missionId("m-1"),
        spacecraftId: spacecraftId("sc-3"),
      }),
    ]),
);

describe("Now's relay refusals (#1211)", () => {
  it("says one line per relay and cause, each to Telemetry › Protocol", async () => {
    server();
    const w = render(callout);
    await flushPromises();
    const links = w.findAll("a");
    expect(links.map((a) => a.text())).toEqual([
      "Telemetry from 2 spacecraft isn't getting through RELAY-3 downlink: their partitions aren't running (since 11-28 19:01Z).",
      "Telemetry from EARENDIL-3 (SCID 3) isn't getting through RELAY-3 downlink: Cadence had already stopped trying its partition (since 11-28 19:03Z).",
    ]);
    expect(links[0]?.attributes("href")).toBe("/protocol?kind=relay_origin_unavailable");
    expect(w.text()).toContain("Raw evidence is kept and can be replayed.");
    w.unmount();
  });

  it("never reads as current when it can't know: offline, degraded receipts, a cut list", async () => {
    server({ receipts: "degraded", truncated: true });
    const w = render(callout);
    await flushPromises();
    expect(w.text()).toContain("May be out of date: Cadence couldn't read when these spacecraft");
    expect(w.text()).toContain("More than 200 are refused; the list is cut.");
    live.connection.value = "offline";
    await flushPromises();
    expect(w.text()).toContain("Shown as read at 11-28 19:45Z: the live connection is down.");
    w.unmount();
  });

  it("says it couldn't check when the read fails", async () => {
    server({ fail: true });
    const w = render(callout);
    await flushPromises();
    expect(w.text()).toBe("Couldn't check for refused relay telemetry.");
    w.unmount();
  });

  it("polls every 30 s until the invalidate topic lands", async () => {
    vi.useFakeTimers();
    const asked = server();
    const w = render(callout);
    await flushPromises();
    await vi.advanceTimersByTimeAsync(OPEN_REFUSALS_POLL_MS);
    await flushPromises();
    expect(asked.filter((u) => u.pathname.endsWith("/open-refusals"))).toHaveLength(2);
    w.unmount();
  });
});

describe("Investigate's Protocol panel (#1211)", () => {
  it("says it couldn't check when the shared read fails, never that nothing is refused", async () => {
    server({ fail: true });
    const w = render(both);
    await flushPromises();
    const panel = w.findComponent(SpacecraftProtocolPanel);
    expect(panel.text()).toContain("Couldn't check for refused relay telemetry.");
    w.unmount();
  });

  it("shares Now's open-refusals read, and shows only this craft's refusal and newest five", async () => {
    const asked = server();
    const w = render(both);
    await flushPromises();
    expect(asked.filter((u) => u.pathname.endsWith("/open-refusals"))).toHaveLength(1);
    const list = asked.find((u) => u.pathname.endsWith("/protocol-anomalies"));
    expect(list?.searchParams.get("spacecraft_id")).toBe("sc-3");
    // Five are shown; one more is asked for, to know whether to say "All of them".
    expect(list?.searchParams.get("limit")).toBe("6");
    const panel = w.findComponent(SpacecraftProtocolPanel);
    expect(panel.text()).toContain("Telemetry from EARENDIL-3 (SCID 3) isn't getting through");
    expect(panel.text()).not.toContain("2 spacecraft");
    expect(panel.findAll("li")).toHaveLength(5);
    expect(panel.text()).toContain("Expected SCID 1, saw 9");
    expect(panel.text()).toContain("All of them in Telemetry › Protocol");
    w.unmount();
  });
});

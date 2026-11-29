import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { createMemoryHistory, createRouter } from "vue-router";
import { missionId, pointId, spacecraftId } from "@/api/index.ts";
import { observation } from "./fixtures.ts";
import ObservationsView from "./ObservationsView.vue";

/** The live hint's callback, so a test can fire `telemetry`. */
const hints: (() => void)[] = [];
vi.mock("@/live/index.ts", async (original) => ({
  ...(await original<typeof import("@/live/index.ts")>()),
  useMissionInvalidation: (_m: unknown, _r: unknown, refetch: () => void) => hints.push(refetch),
}));
afterEach(() => {
  vi.unstubAllGlobals();
  hints.length = 0;
});

const page = (rows: unknown[], next: string | null = null) =>
  new Response(
    JSON.stringify({ data: { unit: "V", observations: rows }, meta: { next_cursor: next } }),
    {
      status: 200,
    },
  );

function stub(answers: Response[]) {
  const urls: string[] = [];
  vi.stubGlobal(
    "fetch",
    vi.fn((url: string) => {
      urls.push(url);
      return Promise.resolve(answers.shift() ?? page([]));
    }),
  );
  return urls;
}

async function mountView(live = false) {
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/", component: { template: "<div />" } },
      { path: "/sc/:scId/:tab", name: "ops.spacecraft", component: { template: "<div />" } },
    ],
  });
  const w = mount(ObservationsView, {
    props: {
      missionId: missionId("m-1"),
      pointId: pointId("EPS.VBAT"),
      spacecraftId: spacecraftId("sc-1"),
      windowKey: "6h",
      resolveWindow: () => ({
        from: new Date("2026-12-01T04:00:00Z"),
        to: new Date("2026-12-01T10:00:00Z"),
      }),
      axis: "receipt" as const,
      live,
    },
    global: { plugins: [router] },
  });
  await flushPromises();
  return w;
}

describe("ObservationsView (#695)", () => {
  it("lists rows newest first with the Observed link, value, delay, revision and chart use", async () => {
    stub([
      page([
        observation(),
        observation({
          sample_id: "smp_0",
          effective: "not_selected",
          revision: 2,
          realm: "replay",
        }),
      ]),
    ]);
    const w = await mountView();
    const rows = w.findAll("tbody tr");
    expect(rows).toHaveLength(2);
    expect(rows[0]?.text()).toContain("23.4 V");
    expect(rows[0]?.text()).toContain("+19s after generation");
    expect(rows[0]?.text()).toContain("In the charts");
    expect(rows[0]?.get("a").attributes("href")).toContain("sample=smp_1");
    expect(rows[1]?.text()).toContain("REPLAY");
    expect(rows[1]?.text()).toContain("Not in the charts: replaced by a decision");
    expect(rows[1]?.text()).toContain("Recorded as canonical");
    expect(w.text()).not.toMatch(/\blate\b/i);
    expect(w.text()).toContain("2 shown");
    w.unmount();
  });

  it("filters by recorded state; none chosen asks for one and reads nothing", async () => {
    const urls = stub([page([observation()]), page([observation()])]);
    const w = await mountView();
    const legend = w.get("fieldset legend").text();
    expect(legend).toBe("Recorded as");
    const boxes = w.findAll("fieldset input[type=checkbox]");
    await boxes[0]?.setValue(false); // Canonical off
    await flushPromises();
    expect(urls.at(-1)).toContain("validity=superseded%2Cconflict%2Cduplicate%2Cadvisory");
    for (const b of boxes.slice(1)) await b.setValue(false);
    await flushPromises();
    const count = urls.length;
    expect(w.text()).toContain("Choose at least one recorded state");
    await flushPromises();
    expect(urls).toHaveLength(count);
    w.unmount();
  });

  it("loads more by cursor and says how many are shown", async () => {
    const urls = stub([page([observation()], "c2"), page([observation({ sample_id: "smp_9" })])]);
    const w = await mountView();
    await w
      .findAll("button")
      .find((b) => b.text() === "Load more")
      ?.trigger("click");
    await flushPromises();
    expect(urls[1]).toContain("cursor=c2");
    expect(w.text()).toContain("2 shown");
    expect(w.findAll("button").some((b) => b.text() === "Load more")).toBe(false);
    w.unmount();
  });

  it("re-reads on a telemetry hint only while the window ends now", async () => {
    vi.useFakeTimers();
    const fixed = stub([page([observation()])]);
    const w = await mountView(false);
    hints.forEach((h) => h());
    await vi.advanceTimersByTimeAsync(16_000);
    expect(fixed).toHaveLength(1);
    w.unmount();
    hints.length = 0;
    const live = stub([page([observation()]), page([observation()])]);
    const l = await mountView(true);
    hints.forEach((h) => h());
    await vi.advanceTimersByTimeAsync(16_000);
    expect(live.length).toBeGreaterThan(1);
    l.unmount();
    vi.useRealTimers();
  });
});

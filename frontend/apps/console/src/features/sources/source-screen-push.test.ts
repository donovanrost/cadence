import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { computed, ref } from "vue";
import { missionId } from "@/api/index.ts";
import SourceScreen from "./SourceScreen.vue";
import type { SourceDetail } from "./api/index.ts";

/** R93 (QA-5402): a run's progress is pushed by `data_source_runs`, never polled. */
const detail = vi.fn<(...args: unknown[]) => Promise<unknown>>();
const list = vi.fn<(...args: unknown[]) => Promise<unknown>>();
const subscriptions: { resources: readonly string[]; refetch: () => void }[] = [];
const connection = ref<"live" | "down">("live");

vi.mock("./api/index.ts", () => ({
  fetchSourceDetail: (...args: unknown[]) => detail(...args),
  fetchSources: (...args: unknown[]) => list(...args),
}));
vi.mock("@/live", () => ({
  useConnection: () => connection,
  useMissionInvalidation: (_m: unknown, resources: readonly string[], refetch: () => void) => {
    subscriptions.push({ resources, refetch });
  },
}));
vi.mock("@/shell", () => ({
  useMissionScope: () =>
    computed(() => ({ mission: { id: missionId("m-1"), name: "EARENDIL" }, organization: {} })),
  useAdminMode: () => ({ active: ref(false) }),
}));

const running: SourceDetail = {
  source: {
    id: "s-1",
    display_name: "Flight store",
    kind: "managed_tsdb",
    owner: "customer",
    health: { status: "healthy", checked_at: "2026-11-13T01:00:00Z" },
    last_received_at: null,
    expected_interval_s: null,
    stale: null,
    credentials: null,
    state: "enabled",
    logical_source: { key: "flight_telemetry", label: "Flight telemetry" },
    isolation_level: "mission_isolated",
    storage: "questdb",
    credentials_ref: null,
    shared: false,
    tsdb_actions: undefined,
  },
  bindings: [],
  runs: [
    {
      job_id: "j1",
      kind: "reconcile",
      status: "running",
      started_at: "2026-11-20T04:00:00Z",
      error: null,
      actions: undefined,
    },
  ],
};

async function open() {
  detail.mockResolvedValue({ ok: true, value: running });
  list.mockResolvedValue({ ok: true, value: { sources: [], canManage: false } });
  const w = mount(SourceScreen, {
    props: { sourceId: "s-1" },
    global: {
      stubs: {
        ApBreadcrumb: true,
        ApPageHeader: true,
        SourceActions: true,
        SourceBindings: true,
        SourceFacts: true,
        SourceRuns: true,
      },
    },
  });
  await flushPromises();
  return w;
}

describe("SourceScreen with a run active", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    detail.mockReset();
    list.mockReset();
    subscriptions.length = 0;
    connection.value = "live";
  });
  afterEach(() => vi.useRealTimers());

  it("makes no request in 30 s, and one when the server pushes a run hint", async () => {
    const w = await open();
    const loaded = detail.mock.calls.length;
    await vi.advanceTimersByTimeAsync(30_000);
    expect(detail.mock.calls.length - loaded).toBe(0);
    const runs = subscriptions.find((s) => s.resources.includes("data_source_runs"));
    expect(runs?.resources).toEqual(["data_source_runs"]);
    runs?.refetch();
    await flushPromises();
    expect(detail.mock.calls.length - loaded).toBe(1);
    expect(list.mock.calls.length).toBe(1);
    w.unmount();
  });

  it("re-reads the detail and the list on a data_sources hint", async () => {
    await open();
    const sources = subscriptions.find((s) => s.resources.includes("data_sources"));
    sources?.refetch();
    await flushPromises();
    expect(detail.mock.calls.length).toBe(2);
    expect(list.mock.calls.length).toBe(2);
  });

  it("says the run state may be old while the live connection is down", async () => {
    const w = await open();
    expect(w.text()).not.toContain("live connection is down");
    connection.value = "down";
    await flushPromises();
    expect(w.text()).toContain("The live connection is down");
  });
});

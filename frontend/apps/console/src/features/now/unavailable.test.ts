import { mount } from "@vue/test-utils";
import { computed } from "vue";
import { describe, expect, it, vi } from "vite-plus/test";
import { decode, missionId } from "@/api/index.ts";
import { actionQueueReader } from "./actionQueue.ts";
import ActionQueuePanel from "./ActionQueuePanel.vue";
import { unavailableWords } from "./unavailable.ts";

vi.mock("@/shell/index.ts", async (original) => ({
  ...(await original<typeof import("@/shell/index.ts")>()),
  useMissionScope: () => computed(() => ({ mission: { id: missionId("m-1"), name: "EARENDIL" } })),
}));
vi.mock("@/features/commands/index.ts", async (original) => ({
  ...(await original<typeof import("@/features/commands/index.ts")>()),
  useCommandAccess: () => computed(() => ({ abort: true, approve: false })),
}));

const body = (meta?: unknown) => ({
  observed_at: "2026-11-08T02:41:17Z",
  counts: { p1: 0, p2: 0, p3: 0, spacecraft_p1: 0 },
  items: [],
  ...(meta === undefined ? {} : { meta }),
});
const read = (meta?: unknown) => {
  const r = decode(actionQueueReader, body(meta));
  if (!r.ok) throw r.error;
  return r.value;
};
const mountPanel = (unavailable: ReturnType<typeof read>["unavailable"]) =>
  mount(ActionQueuePanel, {
    props: {
      state: { status: "ready", value: [], receivedAt: new Date() },
      nominal: 500,
      unshown: [],
      unavailable,
    },
    global: { stubs: { RouterLink: true } },
  });

describe("sources the server could not read", () => {
  it("reads none when meta is absent or empty", () => {
    expect(read().unavailable).toEqual([]);
    expect(read({ unavailable_sources: [] }).unavailable).toEqual([]);
  });

  it("reads the sources and why, and keeps a source it doesn't know", () => {
    const q = read({
      unavailable_sources: [
        { source: "setup", reason: "timeout" },
        { source: "brand_new", reason: "failed" },
      ],
    });
    expect(q.unavailable).toEqual([
      { source: "setup", reason: "timeout" },
      { source: { unrecognized: "brand_new" }, reason: "failed" },
    ]);
    expect(unavailableWords(q.unavailable)).toContain("Setup, brand_new");
  });

  it("names the sources and shows no all-clear while any is missing", () => {
    const wrapper = mountPanel(
      read({ unavailable_sources: [{ source: "alarm_episodes", reason: "failed" }] }).unavailable,
    );
    expect(wrapper.text()).toContain("1 source could not be read: Alarms");
    expect(wrapper.text()).toContain("Alarms failed");
    expect(wrapper.text()).not.toContain("Nothing needs you");
  });

  it("shows the all-clear when every source answered", () => {
    expect(mountPanel([]).text()).toContain("Nothing needs you");
  });
});

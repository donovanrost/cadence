import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { defineComponent, ref } from "vue";
import { missionId } from "@/api/index.ts";
import { usePlanDay } from "./usePlanDay.ts";

// QA-5403 (R96): the plan screen's plan comes with the day's plans, not after them.
const route = { query: {} as Record<string, string> };
vi.mock("vue-router", () => ({ useRoute: () => route, useRouter: () => ({ replace: vi.fn() }) }));
vi.mock("@/live", async (original) => ({
  ...(await original<typeof import("@/live")>()),
  useMissionInvalidation: () => undefined,
  useChannelEvent: () => undefined,
}));
afterEach(() => {
  vi.unstubAllGlobals();
  route.query = {};
});

/** A server that never answers: what is asked before any answer lands is what runs in parallel. */
function silentServer() {
  const asked: string[] = [];
  vi.stubGlobal(
    "fetch",
    vi.fn((input: string) => {
      asked.push(new URL(input, "http://x").pathname + new URL(input, "http://x").search);
      return new Promise<Response>(() => undefined);
    }),
  );
  return asked;
}

function mountDay(focused: string | null = null) {
  const Host = defineComponent({
    setup() {
      usePlanDay(ref(missionId("m-1")), ref("2026-11-17"), ref(focused));
      return () => null;
    },
  });
  return mount(Host);
}

describe("usePlanDay reads (QA-5403)", () => {
  it("reads the day's plans and the day's plan together, before either answers", async () => {
    const asked = silentServer();
    mountDay();
    await flushPromises();
    expect(asked.some((u) => u.endsWith("/contact-plans?day=2026-11-17"))).toBe(true);
    expect(asked.some((u) => u.endsWith("/contact-plans/current?day=2026-11-17"))).toBe(true);
  });

  it("reads no alternatives until a spacecraft is focused", async () => {
    const asked = silentServer();
    mountDay();
    await flushPromises();
    expect(asked.some((u) => u.includes("/alternatives"))).toBe(false);
  });

  it("opens a pinned plan by its id, not by the day", async () => {
    route.query = { plan: "plan-7" };
    const asked = silentServer();
    mountDay();
    await flushPromises();
    expect(asked.some((u) => u.includes("/contact-plans/plan-7"))).toBe(true);
    expect(asked.some((u) => u.includes("/contact-plans/current"))).toBe(false);
  });
});

import { computed, ref } from "vue";
import { mount } from "@vue/test-utils";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import type { InvalidateHint } from "@/live/invalidateHint.ts";
import AuditScreen from "./AuditScreen.vue";

/** R108c: an open audit screen reads the log again when the server says a build of it ended. */
let deliver: (hint: InvalidateHint) => void = () => undefined;
let topicSeen: string | null = null;
vi.mock("@/live/useChannelEvent.ts", () => ({
  useChannelEvent: (
    topic: { value: string | null },
    _event: string,
    _read: unknown,
    handlers: { onEvent: (hint: InvalidateHint) => void },
  ) => {
    topicSeen = topic.value;
    deliver = handlers.onEvent;
  },
}));

const refetch = vi.fn();
vi.mock("./useAuditLog.ts", () => ({
  useAuditLog: () => ({
    state: ref({ status: "loading" }),
    refetch,
    more: vi.fn(),
    moreBusy: ref(false),
    moreError: ref(null),
  }),
}));
vi.mock("./useAuditActor.ts", () => ({
  useAuditActor: () => ({ id: ref(null), options: ref([]) }),
}));
vi.mock("./useAuditExport.ts", () => ({ useAuditExport: () => ({}) }));
vi.mock("@/shell", async (original) => ({
  ...(await original<typeof import("@/shell")>()),
  useConsoleScope: () =>
    computed(() => ({
      kind: "organization" as const,
      organization: {
        id: "org_1",
        slug: "reflect-orbital",
        name: "Reflect Orbital",
        role: "organization_admin",
        capabilities: [],
        missions: [],
      },
    })),
  useSession: () => ({}),
  canAdministerOrganization: () => true,
}));

const hint = (resources: string[]): InvalidateHint => ({ resources, scopes: undefined });

describe("AuditScreen live", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    refetch.mockClear();
    mount(AuditScreen, {
      global: { stubs: { AuditFilters: true, AuditResults: true, AuditUnavailable: true } },
    });
  });
  afterEach(() => vi.useRealTimers());

  it("listens to its organization's channel", () => {
    expect(topicSeen).toBe("organization:org_1");
  });

  it("refetches when a build of the log ended (audit)", () => {
    deliver(hint(["audit"]));
    expect(refetch).toHaveBeenCalledTimes(1);
  });

  it("does not refetch for another resource", () => {
    deliver(hint(["settings"]));
    vi.advanceTimersByTime(10_000);
    expect(refetch).not.toHaveBeenCalled();
  });

  it("a burst of builds refetches at once and once more at the end of the window", () => {
    for (let i = 0; i < 20; i++) deliver(hint(["audit"]));
    expect(refetch).toHaveBeenCalledTimes(1);
    vi.advanceTimersByTime(2000);
    expect(refetch).toHaveBeenCalledTimes(2);
  });
});

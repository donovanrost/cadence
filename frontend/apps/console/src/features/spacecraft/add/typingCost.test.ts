import { flushPromises, mount } from "@vue/test-utils";
import { computed, defineComponent, effectScope, h, reactive, shallowRef } from "vue";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { provideDraft } from "./context.ts";
import { emptyDraft, loadDraft, type Draft, type Proposal } from "./draft.ts";
import ServerChecks from "./ServerChecks.vue";
import { batchOps } from "./stage.ts";
import { DRAFT_SAVE_MS, useDraftSave } from "./useDraftSave.ts";

/**
 * QA-2510: typing in the wizard writes the draft and asks the server for a dry run after a pause,
 * not on every keystroke.
 */
const server = vi.hoisted(() => ({ previews: 0 }));
vi.mock("@/features/changes/index.ts", async (original) => ({
  ...(await original<typeof import("@/features/changes/index.ts")>()),
  previewOps: () => {
    server.previews += 1;
    return Promise.resolve({ ok: true, value: { checks: [] } });
  },
}));
const built = vi.hoisted(() => ({ n: 0 }));
// Each batch differs, as the ops of a different draft do; the read is keyed on them.
vi.mock("./stage.ts", () => ({
  batchOps: vi.fn(() => ({ ok: true, ops: [{ op: String((built.n += 1)) }] })),
}));
vi.mock("@/shell", async (original) => ({
  ...(await original<typeof import("@/shell")>()),
  useMissionScope: () => computed(() => ({ mission: { id: "m1", name: "Earendil" } })),
}));

const STAMP = "Earendil-{scid}";

describe("the draft is written after a pause in typing", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    sessionStorage.clear();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("writes once for a burst of keystrokes, and keeps what was typed when the screen closes", async () => {
    const draft = reactive<Draft>(emptyDraft(STAMP));
    const write = vi.spyOn(Storage.prototype, "setItem");
    const scope = effectScope();
    scope.run(() => useDraftSave("m1", draft));
    for (let i = 1; i <= 20; i += 1) {
      draft.count = String(i);
      await Promise.resolve();
    }
    expect(write).toHaveBeenCalledTimes(0);
    await vi.advanceTimersByTimeAsync(DRAFT_SAVE_MS);
    expect(write).toHaveBeenCalledTimes(1);
    expect(loadDraft("m1")?.count).toBe("20");
    draft.count = "21";
    await Promise.resolve();
    scope.stop();
    expect(loadDraft("m1")?.count).toBe("21");
    write.mockRestore();
  });

  it("keeps what was typed when the page is left within the pause (a reload)", async () => {
    const draft = reactive<Draft>(emptyDraft(STAMP));
    const scope = effectScope();
    scope.run(() => useDraftSave("m1", draft));
    draft.count = "7";
    await Promise.resolve();
    expect(loadDraft("m1")?.count).not.toBe("7");
    window.dispatchEvent(new Event("pagehide"));
    expect(loadDraft("m1")?.count).toBe("7");
    scope.stop();
  });
});

describe("the server dry run follows a pause in typing", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    server.previews = 0;
    vi.mocked(batchOps).mockClear();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("builds the ops and posts once for a burst of changes", async () => {
    const proposal = shallowRef<Proposal>({
      status: "ready",
      report: { rows: [], clashCount: 0, missingScid: 0, missingNorad: 0 },
      profileId: "p1",
    });
    const Host = defineComponent({
      setup() {
        provideDraft({
          draft: emptyDraft(STAMP),
          set: () => undefined,
          directory: () => ({ telemetry: "ok", scids: null }),
          profiles: () => [],
          proposal: () => proposal.value,
        });
        return () => h(ServerChecks);
      },
    });
    const wrapper = mount(Host);
    await flushPromises();
    expect(server.previews).toBe(1);
    const first = vi.mocked(batchOps).mock.calls.length;
    for (let i = 0; i < 30; i += 1) {
      proposal.value = { ...proposal.value, profileId: `p${i}` } as Proposal;
      await Promise.resolve();
      await vi.advanceTimersByTimeAsync(10);
    }
    // 300 ms of typing: nothing built, nothing sent.
    expect(server.previews).toBe(1);
    expect(vi.mocked(batchOps).mock.calls.length).toBe(first);
    await vi.advanceTimersByTimeAsync(500);
    await flushPromises();
    expect(server.previews).toBe(2);
    expect(vi.mocked(batchOps).mock.calls.length).toBe(first + 1);
    wrapper.unmount();
  });
});

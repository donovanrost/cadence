import { defineComponent, h, nextTick, ref, type Ref } from "vue";
import { mount } from "@vue/test-utils";
import { describe, expect, it, vi } from "vite-plus/test";
import type { ApiResult } from "@/api/http.ts";
import { useRemoteQuery } from "@/api/use-remote-query.ts";
import { usePagedQuery } from "@/api/use-paged-query.ts";
import { decoders as d } from "@/api/index.ts";
import { useChannelEvent } from "@/live/useChannelEvent.ts";
import { provideScreenScope } from "./scope.ts";
import type { FrameOutcome, ReadOutcome, ScreenScope } from "./tracker.ts";

const handlers: Record<string, (payload: unknown) => void> = {};
vi.mock("@/live/socket.ts", () => ({
  acquireChannel: () => ({
    channel: {
      on: (event: string, cb: (payload: unknown) => void) => {
        handlers[event] = cb;
        return 1;
      },
      off: () => undefined,
    },
    release: () => undefined,
  }),
  onReconnect: () => () => undefined,
}));

function fakeScope() {
  const reads: { label: string; open: boolean; outcome?: ReadOutcome }[] = [];
  const frames: { label: string; open: boolean; outcome?: FrameOutcome }[] = [];
  const scope: ScreenScope = {
    begin(label) {
      const entry: (typeof reads)[number] = { label, open: true };
      reads.push(entry);
      return (outcome) => {
        if (!entry.open) return;
        entry.open = false;
        entry.outcome = outcome;
      };
    },
    beginFrame(label) {
      const entry: (typeof frames)[number] = { label, open: true };
      frames.push(entry);
      return (outcome) => {
        if (!entry.open) return;
        entry.open = false;
        entry.outcome = outcome;
      };
    },
    markStale: () => () => undefined,
  };
  return { scope, reads, frames };
}

/** Mounts `setup` inside a screen region whose scope is `scope`; the child is named `Probe`. */
function mountIn(scope: ScreenScope, setup: () => void) {
  const Probe = defineComponent({
    name: "Probe",
    __name: "Probe",
    setup() {
      setup();
      return () => h("div");
    },
  });
  const Region = defineComponent({
    setup() {
      provideScreenScope(scope);
      return () => h(Probe);
    },
  });
  return mount(Region);
}

type PageResult = ApiResult<{ items: string[]; next: string | null; meta: null }>;

const flush = async () => {
  await Promise.resolve();
  await nextTick();
};

describe("counting reads for the screen mark", () => {
  it("useRemoteQuery begins once per read and ends it with the outcome", async () => {
    const { scope, reads } = fakeScope();
    const resolvers: ((r: ApiResult<string>) => void)[] = [];
    let query: ReturnType<typeof useRemoteQuery<string, string>> | undefined;
    const wrapper = mountIn(scope, () => {
      query = useRemoteQuery(ref("a"), () => new Promise((resolve) => resolvers.push(resolve)));
    });
    expect(reads).toEqual([{ label: "Probe", open: true }]);
    resolvers[0]?.({ ok: true, value: "x" });
    await flush();
    expect(reads[0]).toMatchObject({ open: false, outcome: "ok" });
    query?.refetch();
    expect(reads).toHaveLength(2);
    resolvers[1]?.({ ok: false, error: { kind: "unavailable", status: 503, message: "no" } });
    await flush();
    expect(reads[1]).toMatchObject({ open: false, outcome: "failed" });
    wrapper.unmount();
  });

  it("a superseded read is cancelled, not failed, and one that never settles is released on dispose", async () => {
    const { scope, reads } = fakeScope();
    const key: Ref<string> = ref("a");
    const wrapper = mountIn(scope, () => {
      useRemoteQuery(key, () => new Promise<ApiResult<string>>(() => undefined));
    });
    key.value = "b";
    await flush();
    expect(reads.map((r) => r.open)).toEqual([true, true]);
    wrapper.unmount();
    expect(reads.map((r) => r.outcome)).toEqual(["cancelled", "cancelled"]);
  });

  it("a coalesced refetch begins its token only when the second read starts", async () => {
    const { scope, reads } = fakeScope();
    const resolvers: ((r: ApiResult<string>) => void)[] = [];
    let query: ReturnType<typeof useRemoteQuery<string, string>> | undefined;
    mountIn(scope, () => {
      query = useRemoteQuery(ref("a"), () => new Promise((resolve) => resolvers.push(resolve)));
    });
    query?.refetch();
    expect(reads).toHaveLength(1);
    resolvers[0]?.({ ok: true, value: "x" });
    await flush();
    expect(reads.map((r) => r.open)).toEqual([false, true]);
  });

  it("outside a screen region nothing is counted and nothing throws", () => {
    const wrapper = mount(
      defineComponent({
        setup() {
          useRemoteQuery(ref("a"), () => new Promise<ApiResult<string>>(() => undefined));
          return () => h("div");
        },
      }),
    );
    wrapper.unmount();
  });

  it("usePagedQuery counts a load, and a failed first page ends it failed", async () => {
    const { scope, reads } = fakeScope();
    const resolvers: ((
      r: ApiResult<{ items: string[]; next: string | null; meta: null }>,
    ) => void)[] = [];
    mountIn(scope, () => {
      usePagedQuery(
        ref("k"),
        () => new Promise<PageResult>((resolve) => resolvers.push(resolve)),
        (item: string) => item,
      );
    });
    expect(reads[0]?.open).toBe(true);
    resolvers[0]?.({ ok: false, error: { kind: "unavailable", status: 500, message: "no" } });
    await flush();
    expect(reads).toHaveLength(1);
    expect(reads[0]).toMatchObject({ open: false, outcome: "failed" });
  });

  it("usePagedQuery ends a successful load ok", async () => {
    const { scope, reads } = fakeScope();
    const resolvers: ((
      r: ApiResult<{ items: string[]; next: string | null; meta: null }>,
    ) => void)[] = [];
    mountIn(scope, () => {
      usePagedQuery(
        ref("k"),
        () => new Promise<PageResult>((resolve) => resolvers.push(resolve)),
        (item: string) => item,
      );
    });
    resolvers[0]?.({ ok: true, value: { items: ["a"], next: "c2", meta: null } });
    await flush();
    expect(reads[0]).toMatchObject({ open: false, outcome: "ok" });
  });
});

describe("firstFrame on useChannelEvent", () => {
  const reader = d.object({ n: d.integer });

  it("is released by the first event, decoded or malformed", () => {
    const { scope, frames } = fakeScope();
    mountIn(scope, () => {
      useChannelEvent(ref("t"), "snap", reader, { onEvent: () => undefined, firstFrame: true });
    });
    expect(frames).toEqual([{ label: "snap", open: true }]);
    handlers["snap"]?.({ n: "bad" });
    expect(frames[0]).toMatchObject({ open: false, outcome: "malformed" });
  });

  it("is released when the topic goes null or the owner ends, and not begun without the option", () => {
    const { scope, frames } = fakeScope();
    const topic = ref<string | null>("t");
    const wrapper = mountIn(scope, () => {
      useChannelEvent(topic, "snap", reader, { onEvent: () => undefined, firstFrame: true });
      useChannelEvent(topic, "other", reader, { onEvent: () => undefined });
    });
    expect(frames).toHaveLength(1);
    topic.value = null;
    return nextTick().then(() => {
      expect(frames[0]).toMatchObject({ open: false, outcome: "cancelled" });
      topic.value = "t2";
      return nextTick().then(() => {
        expect(frames).toHaveLength(2);
        wrapper.unmount();
        expect(frames[1]?.open).toBe(false);
      });
    });
  });

  it("releases with ok on a decoded event", () => {
    const { scope, frames } = fakeScope();
    mountIn(scope, () => {
      useChannelEvent(ref("t"), "snap", reader, { onEvent: () => undefined, firstFrame: true });
    });
    handlers["snap"]?.({ n: 1 });
    expect(frames[0]).toMatchObject({ outcome: "ok" });
  });
});

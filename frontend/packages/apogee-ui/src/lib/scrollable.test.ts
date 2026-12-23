import { mount } from "@vue/test-utils";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { defineComponent, h, ref } from "vue";
import { useScrollable } from "./scrollable.ts";

/** A ResizeObserver the test fires by hand, and a node whose size it can set. */
let fire: () => void = () => undefined;
class FakeObserver {
  constructor(callback: () => void) {
    fire = callback;
  }
  observe() {}
  disconnect() {}
}

const Region = defineComponent({
  setup(_, { expose }) {
    const el = ref<HTMLElement | null>(null);
    const scrollable = useScrollable(el);
    expose({ scrollable });
    return () => h("div", { ref: el, tabindex: scrollable.value ? 0 : undefined });
  },
});

beforeEach(() => {
  vi.stubGlobal("ResizeObserver", FakeObserver);
  vi.stubGlobal("requestAnimationFrame", (cb: () => void) => setTimeout(cb, 0));
  vi.stubGlobal("cancelAnimationFrame", (id: number) => clearTimeout(id));
  vi.useFakeTimers();
});
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe("useScrollable", () => {
  it("measures at the next frame, once for a burst of notifications (QA-2004)", async () => {
    const wrapper = mount(Region, { attachTo: document.body });
    const node = wrapper.element as HTMLElement;
    const reads = vi.fn(() => 500);
    Object.defineProperty(node, "scrollHeight", { get: reads, configurable: true });
    Object.defineProperty(node, "clientHeight", { value: 100, configurable: true });
    reads.mockClear();
    fire();
    fire();
    fire();
    expect(reads).not.toHaveBeenCalled();
    vi.advanceTimersByTime(20);
    expect(reads).toHaveBeenCalledTimes(1);
    await wrapper.vm.$nextTick();
    expect(wrapper.attributes("tabindex")).toBe("0");
    wrapper.unmount();
  });

  it("does not measure after unmount", () => {
    const wrapper = mount(Region, { attachTo: document.body });
    const node = wrapper.element as HTMLElement;
    const reads = vi.fn(() => 0);
    Object.defineProperty(node, "scrollHeight", { get: reads, configurable: true });
    reads.mockClear();
    fire();
    wrapper.unmount();
    vi.advanceTimersByTime(20);
    expect(reads).not.toHaveBeenCalled();
  });
});

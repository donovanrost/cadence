import { flushPromises, mount } from "@vue/test-utils";
import { defineComponent, h } from "vue";
import { describe, expect, it, vi } from "vite-plus/test";

type Listener = (event: { matches: boolean }) => void;
const listeners: Listener[] = [];
let matches = false;
vi.stubGlobal("matchMedia", () => ({
  get matches() {
    return matches;
  },
  addEventListener: (_: string, listener: Listener) => listeners.push(listener),
}));

const { responsive } = await import("./responsive.ts");
const { setActiveScreenTracker } = await import("@/observability/screen/scope.ts");

const Desktop = defineComponent({ render: () => h("p", "desktop") });
const Mobile = defineComponent({ render: () => h("p", "mobile") });

describe("responsive", () => {
  it("renders the desktop screen, then the mobile one when the viewport drops below 768", async () => {
    const Screen = responsive(
      () => Promise.resolve(Desktop),
      () => Promise.resolve(Mobile),
    );
    const wrapper = mount(Screen);
    await flushPromises();
    expect(wrapper.text()).toBe("desktop");
    matches = true;
    for (const listener of listeners) listener({ matches: true });
    await flushPromises();
    expect(wrapper.text()).toBe("mobile");
  });

  it("holds the screen-ready mark while a screen chunk loads", async () => {
    const opened: string[] = [];
    const closed: string[] = [];
    setActiveScreenTracker({
      scope: {
        begin: (label: string) => {
          opened.push(label);
          return (outcome: string) => closed.push(outcome);
        },
      },
    } as never);
    const Screen = responsive(
      () => Promise.resolve(Desktop),
      () => Promise.resolve(Mobile),
    );
    mount(Screen);
    expect(opened).toHaveLength(1);
    expect(opened[0]).toMatch(/^chunk:/);
    await flushPromises();
    expect(closed).toEqual(["ok"]);
    setActiveScreenTracker(null);
  });
});

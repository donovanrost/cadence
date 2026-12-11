import { mount } from "@vue/test-utils";
import { afterEach, describe, expect, it } from "vite-plus/test";
import ApLoadMore from "./ApLoadMore.vue";

const mounted: { unmount: () => void }[] = [];
function show(props: Record<string, unknown>) {
  const w = mount(ApLoadMore, {
    props: { shown: 40, hasMore: true, ...props },
    attachTo: document.body,
  });
  mounted.push(w);
  return w;
}
afterEach(() => mounted.splice(0).forEach((w) => w.unmount()));

describe("ApLoadMore", () => {
  it("counts shown of total with the noun and note", () => {
    const w = show({ total: 1204, noun: "active alarms", note: "worst first" });
    expect(w.text()).toContain("40 of 1,204 active alarms shown · worst first");
  });

  it("counts without a total", () => {
    expect(show({}).text()).toContain("40 shown");
  });

  it("says no count when the screen already says it above the list", () => {
    const w = show({ shown: undefined });
    expect(w.text()).not.toContain("shown");
    expect(w.text()).toContain("Load more");
  });

  it("asks for more on click and uses its label", async () => {
    const w = show({ label: "Load older" });
    const button = w.get("button");
    expect(button.text()).toBe("Load older");
    await button.trigger("click");
    expect(w.emitted("more")).toHaveLength(1);
  });

  it("is disabled with its reason while loading, and does not emit", async () => {
    const w = show({ busy: true });
    const button = w.get("button");
    expect(button.attributes("aria-disabled")).toBe("true");
    expect(button.text()).toContain("Loading…");
    await button.trigger("click");
    expect(w.emitted("more")).toBeUndefined();
  });

  it("stays on the last page, disabled with the end reason, and keeps focus", async () => {
    const w = show({ hasMore: true });
    const button = w.get("button");
    (button.element as HTMLElement).focus();
    await w.setProps({ hasMore: false, endReason: "Every pass is shown" });
    expect(button.attributes("aria-disabled")).toBe("true");
    expect(button.text()).toContain("Every pass is shown");
    expect(document.activeElement).toBe(button.element);
  });

  it("keeps an always-mounted alert that says a failure with its reason", async () => {
    const w = show({ noun: "spacecraft" });
    const alert = w.get('[role="alert"]');
    expect(alert.text()).toBe("");
    await w.setProps({ error: "The server is busy." });
    expect(w.get('[role="alert"]').element).toBe(alert.element);
    expect(alert.text()).toBe("Couldn't load more spacecraft: The server is busy.");
    await w.setProps({ error: "" });
    expect(alert.text()).toBe("Couldn't load more spacecraft.");
    await w.setProps({ error: null });
    expect(alert.text()).toBe("");
  });
});

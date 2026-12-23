import { mount, type DOMWrapper } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import ApRemote from "./ApRemote.vue";
import type { RemoteState } from "./remote-state.ts";

/** a11y B6 (#276, ux): a first load's failure is read politely; after the person's Retry, an alert. */
const failed: RemoteState<string> = {
  status: "failed",
  error: { kind: "unavailable", status: 503, message: "Cadence is unavailable." },
};
const ready: RemoteState<string> = { status: "ready", value: "x", receivedAt: new Date(0) };

describe("ApRemote's failure role", () => {
  const roleOf = (w: { findAll(selector: string): DOMWrapper<Element>[] }) =>
    w
      .findAll("[role]")
      .find((e) => e.text().includes("Retry"))
      ?.attributes("role");

  it("is polite on load, an alert after Retry, polite again once a load succeeds", async () => {
    const w = mount(ApRemote, { props: { state: failed } });
    expect(roleOf(w)).toBe("status");
    await w.get("button").trigger("click");
    expect(w.emitted("retry")).toHaveLength(1);
    expect(roleOf(w)).toBe("alert");
    await w.setProps({ state: ready });
    await w.setProps({ state: failed });
    expect(roleOf(w)).toBe("status");
  });

  it("is an alert when the screen says the load follows the person's act", () => {
    const w = mount(ApRemote, { props: { state: failed, acted: true } });
    expect(roleOf(w)).toBe("alert");
  });
});

describe("ApRemote with a stale value (QA-2509, QA-2412)", () => {
  const stale: RemoteState<string> = {
    status: "ready",
    value: "old body",
    receivedAt: new Date("2026-12-17T09:40:02Z"),
    stale: {
      reason: "refresh_failed",
      error: { kind: "unavailable", status: 503, message: "Cadence is unavailable." },
      at: new Date("2026-12-17T09:41:05Z"),
    },
  };
  const mountStale = (state: RemoteState<string>) =>
    mount(ApRemote, {
      props: { state },
      slots: { default: (p: { value: unknown }) => `body:${String(p.value)}` },
    });

  it("keeps the body, says the refresh failed and when the data was read, and Retry emits", async () => {
    const w = mountStale(stale);
    const text = w.text().replace(/\s+/g, " ");
    expect(text).toContain("body:old body");
    expect(text).toContain("Couldn't refresh: Cadence is unavailable.. Showing data read at");
    expect(w.find('[role="status"]').exists()).toBe(true);
    await w.get("button").trigger("click");
    expect(w.emitted("retry")).toHaveLength(1);
    expect(w.find('[role="alert"]').exists()).toBe(true);
  });

  it("says the live updates stopped, with no Retry", () => {
    const w = mountStale({
      status: "ready",
      value: "old body",
      receivedAt: new Date(0),
      stale: { reason: "no_heartbeat", since: new Date(0) },
    });
    expect(w.text()).toContain("Live updates stopped. Showing data read at");
    expect(w.text()).toContain("body:old body");
    expect(w.find("button").exists()).toBe(false);
  });

  it("shows no callout for a fresh value", () => {
    expect(mountStale(ready).text()).toBe("body:x");
  });
});

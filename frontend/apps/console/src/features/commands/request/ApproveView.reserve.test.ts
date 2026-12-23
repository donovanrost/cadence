import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import type { RemoteState } from "@/api/index.ts";
import ApproveView from "./ApproveView.vue";

/**
 * QA-MS3b04: the re-check (A2) lands after the request and grows from one line to a row per check
 * (about 1,000 px on a phone), pushing A3 and the decision below it. While it loads, the panel holds
 * the room the checks will take.
 */
const group = { id: "g1", targets: [], commands: [], target_count: 0 };
const stubs = {
  QueuePanel: true,
  DecisionPanel: true,
  RequestBrief: { template: '<div><slot name="checks" /></div>' },
};

function mountWith(review: RemoteState<unknown>) {
  return mount(ApproveView, {
    props: {
      group: group as never,
      review: review as never,
      queue: [],
      viewerId: "u1",
      canApprove: true,
      nameOf: () => "",
    },
    global: { stubs },
  });
}

describe("the re-check panel holds its place while the preflight is on the way (QA-MS3b04)", () => {
  it("reserves the rows of a typical re-check on a phone and on a desktop while loading", () => {
    const w = mountWith({ status: "loading" });
    const slot = w.get("[data-testid=review-slot]");
    expect(slot.classes()).toContain("min-h-[308px]");
    expect(slot.classes()).toContain("max-md:min-h-[770px]");
    w.unmount();
  });

  it("lets go of the reserve once the re-check has landed", () => {
    const w = mountWith({
      status: "ready",
      value: { checks: [], targets: [], commands: [] },
      receivedAt: new Date(0),
    });
    const classes = w.get("[data-testid=review-slot]").classes();
    expect(classes.some((c) => c.includes("min-h-["))).toBe(false);
    w.unmount();
  });
});

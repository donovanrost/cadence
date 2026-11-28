import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { createMemoryHistory, createRouter } from "vue-router";
import BookingIssues from "./BookingIssues.vue";

type Row = InstanceType<typeof BookingIssues>["$props"]["rows"][number];
const row = (r: Partial<Row>): Row => ({
  snapshotId: "s-1",
  spacecraftId: "sc-312",
  sentence:
    "Not sent · SVB-1 03:00Z: Cadence has no provider name for this spacecraft. Set its provider spacecraft reference.",
  next: "spacecraft",
  code: "missing_provider_spacecraft_reference",
  ...r,
});

async function render(rows: readonly Row[]) {
  const stub = { render: () => null };
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/plan", name: "ops.contacts.plan", component: stub },
      { path: "/sc/:spacecraftId", name: "setup.spacecraft.one", component: stub },
    ],
  });
  await router.push("/plan");
  return mount(BookingIssues, {
    props: { rows, planId: "plan-1", nameOf: () => ({ name: "EARENDIL-312", scid: 312 }) },
    global: { plugins: [router] },
  });
}

describe("A · Demand booking rows (#1201)", () => {
  it("a missing provider name links to the craft's page, at its provider name", async () => {
    const w = await render([row({})]);
    const link = w.findAll("a").find((a) => a.text() === "Set provider name");
    expect(link?.attributes("href")).toBe("/sc/sc-312#provider-name");
    w.unmount();
  });

  it("offers no link when the row doesn't say which spacecraft", async () => {
    const w = await render([row({ spacecraftId: null })]);
    expect(w.text()).not.toContain("Set provider name");
    w.unmount();
  });
});

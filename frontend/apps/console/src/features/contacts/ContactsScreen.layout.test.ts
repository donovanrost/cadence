import { computed } from "vue";
import { flushPromises, mount } from "@vue/test-utils";
import { createMemoryHistory, createRouter } from "vue-router";
import { describe, expect, it, vi } from "vite-plus/test";
import { decode } from "@/api/index.ts";
import { passesPageReader } from "./api/index.ts";

/**
 * QA-MS3b01: the "synthetic windows" note arrived with the passes above the whole screen and pushed
 * every panel down by its own height (CLS 0.152 on a desktop). It now follows the schedule inside
 * the schedule's own panel.
 */
const passes = decode(passesPageReader, {
  from: "2026-11-09T00:00:00Z",
  to: "2026-11-09T06:00:00Z",
  counts: { total: 1, booked: 1, hand_started: 0, in_contact: 0, upcoming: 1, synthetic: 1 },
  passes: [
    {
      id: "pass-1",
      kind: "contact",
      state: "confirmed",
      pass_phase: "scheduled",
      delivery_state: "pending",
      spacecraft_id: "sc-1",
      spacecraft: { id: "sc-1", name: "EARENDIL-001", scid: 1 },
      station: { ref: "SVL", id: "gs-svl", code: "SVB", name: "Svalbard" },
      antenna: null,
      starts_at: "2099-11-09T02:30:00Z",
      ends_at: "2099-11-09T02:38:00Z",
      uplink_capable: null,
      source: { provider: "p", provider_name: "Simulator", synthetic: true },
      max_elevation_deg: null,
      elevation_source: null,
      predicted_pass_id: null,
      plan: null,
      attention: null,
    },
  ],
});
if (!passes.ok) throw new Error(passes.error.message);

vi.mock("@/shell/index.ts", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/shell/index.ts")>()),
  useMissionScope: () => computed(() => ({ mission: { id: "m1" } })),
}));
vi.mock("@/live/index.ts", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/live/index.ts")>()),
  useMissionInvalidation: () => {},
}));
vi.mock("@/features/commands/index.ts", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/features/commands/index.ts")>()),
  useCommandAccess: () => ({ abort: false }),
}));
vi.mock("@/features/scheduling/index.ts", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/features/scheduling/index.ts")>()),
  AvailabilityNote: { render: () => null },
  fetchAvailability: () => new Promise(() => {}),
}));
vi.mock("./api/index.ts", async (importOriginal) => ({
  ...(await importOriginal<typeof import("./api/index.ts")>()),
  fetchPasses: () => Promise.resolve({ ok: true, value: passes.value }),
  fetchStations: () => Promise.resolve({ ok: true, value: { stations: [{ id: "gs-svl" }] } }),
  fetchFindings: () => new Promise(() => {}),
  fetchWaitingGroups: () => new Promise(() => {}),
  fetchPassOrContact: () => new Promise(() => {}),
}));

import ContactsScreen from "./ContactsScreen.vue";

describe("the synthetic-passes note does not push the screen down (QA-MS3b01)", () => {
  it("sits inside the schedule panel, after the passes, not above the panels", async () => {
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [
        { path: "/", name: "ops.contacts", component: { render: () => null } },
        ...["plan", "review", "history", "live"].map((n) => ({
          path: `/${n}`,
          name: `ops.contacts.${n}`,
          component: { render: () => null },
        })),
        { path: "/stations", name: "setup.stations", component: { render: () => null } },
      ],
    });
    await router.push("/");
    const w = mount(ContactsScreen, {
      global: {
        plugins: [router],
        stubs: { SelectedPassPanel: true, ContactRecordPanel: true, BookPassSheet: true },
      },
    });
    await flushPromises();
    const note = w
      .findAll("div, p")
      .find((n) => n.text().startsWith("These passes are the simulator"));
    expect(note, "the note shows for synthetic passes").toBeDefined();
    expect(note?.element.closest("[data-gantt-slot]")).not.toBeNull();
    // Nothing is drawn between the header row and the first panel: the Ground track panel is the
    // first sibling after the section tabs row.
    const root = w.element as HTMLElement;
    const aboveD1 = [...root.children].filter((c) =>
      (c.textContent ?? "").startsWith("These passes are the simulator"),
    );
    expect(aboveD1).toHaveLength(0);
    w.unmount();
  });
});

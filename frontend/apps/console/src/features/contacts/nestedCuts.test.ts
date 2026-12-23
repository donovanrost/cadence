import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId } from "@/api";
import ContactRecordView from "./ContactRecordView.vue";
import PassChangeHistory from "./PassChangeHistory.vue";

// QA-2416 (R133): a contact record's bindings and a pass's window moves are cut (readers:
// capDegrade.cap.test.ts) with no server bound; each says "first N of M".
vi.mock("@/live/index.ts", async (original) => ({
  ...(await original<typeof import("@/live/index.ts")>()),
  useMissionInvalidation: () => undefined,
}));
afterEach(() => vi.unstubAllGlobals());
const id = (n: number) => `0193a000-0000-7000-8000-${String(n).padStart(12, "0")}`;
const answer = (data: unknown) =>
  vi.stubGlobal(
    "fetch",
    vi.fn(() => Promise.resolve(new Response(JSON.stringify({ data }), { status: 200 }))),
  );

describe("a contact record whose path holds more bindings than the console lists", () => {
  it("says the first 50 of 52 provider bindings", async () => {
    answer({
      subject: { id: "sc-1", kind: "scheduled" },
      scheduled: {
        id: "sc-1",
        current_revision: 3,
        lifecycle_state: "scheduled",
        starts_at: "2026-11-16T02:59:40Z",
        ends_at: "2026-11-16T03:08:52Z",
        realized_id: null,
        provider_contact_ref: null,
      },
      realized: null,
      paths: [
        {
          side: "scheduled",
          id: id(1),
          direction: "downlink",
          selection: "primary",
          source_endpoint_ref: null,
          provider_bindings: Array.from({ length: 52 }, (_, n) => ({
            id: id(n),
            adapter_key: "a",
          })),
          transport_bindings: [],
        },
      ],
      sources: [],
      intents: [],
      revisions: { entries: [], next_cursor: null },
      truncated: false,
    });
    const w = mount(ContactRecordView, {
      props: { missionId: missionId("m1"), contactId: "sc-1", alone: true },
      global: { stubs: { RouterLink: true } },
    });
    await flushPromises();
    expect(w.text()).toContain("(first 50 of 52)");
  });
});

describe("a pass moved more often than the console lists", () => {
  it("says the first 100 of 103 window moves", async () => {
    const move = (n: number) => ({
      at: "2026-11-14T12:05:00Z",
      before: { starts_at: "2026-11-14T12:00:00Z", ends_at: "2026-11-14T12:10:00Z" },
      after: { starts_at: `2026-11-14T12:0${n % 10}:00Z`, ends_at: "2026-11-14T12:10:00Z" },
      classification: "observed",
      provider_change_id: null,
    });
    answer({
      id: "pass-3",
      kind: "contact",
      state: "confirmed",
      pass_phase: "scheduled",
      delivery_state: "pending",
      spacecraft_id: "sc-3",
      spacecraft: { id: "sc-3", name: "EARENDIL-003", scid: 3 },
      station: { ref: "brs", id: null, code: "BRS", name: "Brisbane" },
      antenna: null,
      starts_at: "2026-11-14T12:00:00Z",
      ends_at: "2026-11-14T12:10:00Z",
      uplink_capable: true,
      source: { provider: "p-1", provider_name: "Northlight", synthetic: false },
      max_elevation_deg: null,
      elevation_source: null,
      predicted_pass_id: null,
      plan: null,
      ended_by: null,
      replaced_by: null,
      booking_evidence: null,
      attested_by: null,
      uplink_confirmed: null,
      attention: null,
      uplink_readiness: null,
      provider_revision: null,
      window_moves: Array.from({ length: 103 }, (_, n) => move(n)),
    });
    const w = mount(PassChangeHistory, {
      props: {
        missionId: missionId("m1"),
        passId: "pass-3",
        provider: "Northlight",
        liveChangeId: null,
        now: new Date("2026-11-14T12:30:00Z"),
      },
      global: { stubs: { RouterLink: true } },
    });
    await flushPromises();
    expect(w.text()).toContain("Showing the first 100 of 103 window moves.");
  });
});

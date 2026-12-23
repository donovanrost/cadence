import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { defineComponent, ref } from "vue";
import { missionId } from "@/api/index.ts";
import { useLostBookings } from "@/features/replan/useLostBookings.ts";
import { usePassResolutions } from "./usePassResolutions.ts";

vi.mock("@/live", async (original) => ({
  ...(await original<typeof import("@/live")>()),
  useMissionInvalidation: () => undefined,
}));
afterEach(() => vi.unstubAllGlobals());

const row = (id: string, o: Record<string, unknown> = {}) => ({
  id,
  kind: "contact",
  state: "confirmed",
  pass_phase: "scheduled",
  delivery_state: "pending",
  spacecraft_id: "spacecraft-earendil-003",
  spacecraft: { id: "spacecraft-earendil-003", name: "EARENDIL-003", scid: 3 },
  station: { ref: "brs", id: null, code: "BRS", name: "Brisbane" },
  antenna: null,
  starts_at: "2026-11-17T14:00:00Z",
  ends_at: "2026-11-17T14:10:00Z",
  uplink_capable: true,
  source: { provider: "p-1", provider_name: "Northlight", synthetic: false },
  max_elevation_deg: null,
  elevation_source: null,
  predicted_pass_id: null,
  plan: null,
  attention: null,
  ...o,
});
const open = (id: string) => ({
  id,
  source: "pass_resolution",
  conflict: null,
  state: "open",
  acknowledged_by: null,
  contact_id: null,
  station: null,
  provider: null,
  starts_at: null,
  raised_at: "2026-11-17T12:00:00Z",
  provider_message: null,
  resolution: null,
});

/** A server that answers every read with `passes`, counting them as `total`; the urls it saw. */
function server(passes: readonly unknown[], total: number) {
  const asked: URL[] = [];
  vi.stubGlobal(
    "fetch",
    vi.fn((input: string) => {
      asked.push(new URL(input, "http://x"));
      const counts = {
        total,
        booked: total,
        hand_started: 0,
        in_contact: 0,
        upcoming: 0,
        synthetic: 0,
      };
      const data = { from: "2026-11-17T00:00:00Z", to: "2026-11-18T00:00:00Z", counts, passes };
      return Promise.resolve(new Response(JSON.stringify({ data, meta: { next_cursor: null } })));
    }),
  );
  return asked;
}

describe("Plan reads the day's pass resolutions as one filtered page (R84, QA-5201)", () => {
  it("asks attention=open with a limit, once, however many passes the day holds", async () => {
    const asked = server([row("p-1", { attention: open("a-1") })], 5_000);
    let read: ReturnType<typeof usePassResolutions> | undefined;
    mount(
      defineComponent({
        setup() {
          read = usePassResolutions(ref(missionId("m-1")), ref("2026-11-17"));
          return () => null;
        },
      }),
    );
    await flushPromises();
    expect(asked).toHaveLength(1);
    expect(asked[0]?.searchParams.get("attention")).toBe("open");
    expect(asked[0]?.searchParams.get("limit")).toBe("100");
    expect(asked[0]?.searchParams.get("cursor")).toBeNull();
    expect(read?.passes.value.map((p) => p.id)).toEqual(["p-1"]);
    expect(read?.total.value).toBe(5_000);
  });
});

describe("Re-plan reads lost bookings by state, and covering bookings by id (R84)", () => {
  const plan = { window: { from: "2026-11-17T00:00:00Z", to: "2026-11-18T00:00:00Z" } };

  it("asks the lost states over the window, and no covering read without a proposal", async () => {
    const asked = server([row("p-1", { state: "rejected" })], 1);
    mount(
      defineComponent({
        setup() {
          useLostBookings(ref(missionId("m-1")), ref(plan as never), ref(null));
          return () => null;
        },
      }),
    );
    await flushPromises();
    expect(asked).toHaveLength(1);
    expect(asked[0]?.searchParams.get("states")).toBe("rejected,failed,canceled,unknown");
    expect(asked[0]?.searchParams.get("ids")).toBeNull();
  });

  it("asks the covering bookings by id, and keeps only the rows it is given", async () => {
    const asked = server([row("c-1")], 1);
    let read: ReturnType<typeof useLostBookings> | undefined;
    mount(
      defineComponent({
        setup() {
          read = useLostBookings(
            ref(missionId("m-1")),
            ref(plan as never),
            ref({ diff: { covered: [{ covered_by: "c-1" }, { covered_by: "c-1" }] } } as never),
          );
          return () => null;
        },
      }),
    );
    await flushPromises();
    const byId = asked.filter((u) => u.searchParams.has("ids"));
    expect(byId).toHaveLength(1);
    expect(byId[0]?.searchParams.get("ids")).toBe("c-1");
    expect(read?.passes.value.map((p) => p.id)).toEqual(["c-1"]);
  });
});

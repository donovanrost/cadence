import { describe, expect, it, vi } from "vite-plus/test";
import { decode, decoders as d } from "@/api/index.ts";
import { passReader, stationsReader } from "./api/index.ts";
import { contactRecordReader } from "./records.ts";
import { routesReader } from "./routes.ts";
import { searchReader } from "./singleBookings.ts";

/** QA-2416: lists that grow with the fleet or a pass's history thin; they never fail the read. */
const id = (n: number) => `0193a000-0000-7000-8000-${String(n).padStart(12, "0")}`;
const quiet = () => vi.spyOn(console, "warn").mockImplementation(() => {});
const spacecraft = { id: "spacecraft-earendil-003", name: "EARENDIL-003", scid: 3 };
const notReady = (n: number) => ({ code: `c${n}`, message: `Route ${n} is not ready` });

describe("contact lists past their cap", () => {
  it("reads the first 1000 ground stations and counts the rest", () => {
    const warn = quiet();
    const stations = Array.from({ length: 1_004 }, (_, n) => ({
      id: id(n),
      display_name: `S${n}`,
      code: `S${n}`,
    }));
    const r = decode(stationsReader, { stations });
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.value.stations).toHaveLength(1_000);
      expect(d.omittedOf(r.value.stations)).toBe(4);
    }
    warn.mockRestore();
  });

  it("reads the first 500 ready routes and 50 findings of a spacecraft", () => {
    const warn = quiet();
    const route = (n: number) => ({
      key: `k${n}`,
      name: "S-band",
      provider: { id: id(n), name: "Northlight" },
      transport: { id: id(n), version: 1, name: "T" },
      service_name: null,
      station: null,
      uplink: null,
    });
    const r = decode(routesReader, {
      spacecraft,
      routes: Array.from({ length: 503 }, (_, n) => route(n)),
      not_ready: Array.from({ length: 52 }, (_, n) => notReady(n)),
      limits: { max_window_s: 604800, max_reach_s: 2592000, reach_until: "2026-12-30T00:00:00Z" },
    });
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.value.routes).toHaveLength(500);
      expect(d.omittedOf(r.value.routes)).toBe(3);
      expect(d.omittedOf(r.value.not_ready)).toBe(2);
    }
    warn.mockRestore();
  });

  it("reads a search with more than 50 route findings", () => {
    const warn = quiet();
    const r = decode(searchReader, {
      spacecraft,
      window: { from: "2026-12-19T00:00:00Z", to: "2026-12-20T00:00:00Z" },
      offers: [],
      hidden: { no_uplink_route: 0 },
      not_ready: Array.from({ length: 51 }, (_, n) => notReady(n)),
      truncated: false,
    });
    expect(r.ok).toBe(true);
    if (r.ok) expect(d.omittedOf(r.value.not_ready)).toBe(1);
    warn.mockRestore();
  });

  it("reads a pass moved more than 100 times and counts the older moves", () => {
    const warn = quiet();
    const move = (n: number) => ({
      at: "2026-11-14T12:05:00Z",
      before: { starts_at: "2026-11-14T12:00:00Z", ends_at: "2026-11-14T12:10:00Z" },
      after: { starts_at: `2026-11-14T12:0${n % 10}:00Z`, ends_at: "2026-11-14T12:10:00Z" },
      classification: "observed",
      provider_change_id: id(n),
    });
    const r = decode(passReader, {
      id: "pass-3",
      kind: "contact",
      state: "confirmed",
      pass_phase: "scheduled",
      delivery_state: "pending",
      spacecraft_id: spacecraft.id,
      spacecraft,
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
    expect(r.ok).toBe(true);
    if (r.ok && r.value.window_moves) {
      expect(r.value.window_moves).toHaveLength(100);
      expect(d.omittedOf(r.value.window_moves)).toBe(3);
    }
    warn.mockRestore();
  });

  it("reads a path with more than 50 bindings and counts the rest", () => {
    const warn = quiet();
    const r = decode(contactRecordReader, {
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
          transport_bindings: Array.from({ length: 51 }, (_, n) => ({
            id: id(n),
            family_key: "tcp",
            target_scope: "mission",
          })),
        },
      ],
      sources: [],
      intents: [],
      revisions: { entries: [], next_cursor: null },
      truncated: false,
    });
    expect(r.ok).toBe(true);
    if (r.ok) {
      const path = r.value.paths[0];
      expect(path?.provider_bindings).toHaveLength(50);
      expect(d.omittedOf(path?.provider_bindings ?? [])).toBe(2);
      expect(d.omittedOf(path?.transport_bindings ?? [])).toBe(1);
    }
    warn.mockRestore();
  });
});

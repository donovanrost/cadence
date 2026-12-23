import { describe, expect, it } from "vite-plus/test";
import { decoders as d } from "@/api";
import { optionsReader, providersReader, stationsReader } from "./api.ts";

/** QA-2416 (R127): stations, providers and grants grow with the mission; past their cap they thin. */

const rep = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));
const station = (i: number) => ({
  id: `gs-${i}`,
  display_name: `Station ${i}`,
  code: null,
  provider: null,
  region: null,
  lifecycle_state: "active",
  transport_count: null,
  routing_rule_count: null,
  health: null,
});
const provider = (i: number) => ({
  id: `p-${i}`,
  name: `Provider ${i}`,
  provider_type: "ksat",
  account: null,
  status: { lifecycle_state: "active", last_validated_at: null, last_synced_at: null },
  station_count: 0,
  version: 1,
  policy_mode: "approval_required",
  grant: null,
  health: {
    validate: { status: null, checked_at: null, error: null },
    sync: { status: null, checked_at: null, error: null },
  },
  ephemeris: {
    orbit_source: null,
    uploaded: 0,
    failed: 0,
    not_ready: 0,
    pending: 0,
    lookup: 0,
    norad_id_missing: 0,
  },
});
const grant = (i: number, stations: unknown = null) => ({
  id: `g-${i}`,
  version: 1,
  account: { id: "a-1", name: "Account", provider: { key: "ksat", label: "KSAT" } },
  allowed_stations: stations,
  allowed_services: null,
});

describe("stations and providers past their caps", () => {
  it("reads the first 5000 stations and counts the rest", () => {
    const read = stationsReader({ stations: rep(5_003, station) });
    expect(read.stations).toHaveLength(5_000);
    expect(d.omittedOf(read.stations)).toBe(3);
  });
  it("reads the first 500 providers and counts the rest", () => {
    const read = providersReader({ providers: rep(503, provider), permissions: [] });
    expect(read.providers).toHaveLength(500);
    expect(d.omittedOf(read.providers)).toBe(3);
  });
});

describe("provider options past their caps", () => {
  const options = (grants: unknown[]) => ({ grants, policy_modes: [], deadline_behaviors: [] });
  it("reads the first 200 grants and counts the rest", () => {
    const read = optionsReader(options(rep(203, (i) => grant(i))));
    expect(read.grants).toHaveLength(200);
    expect(d.omittedOf(read.grants)).toBe(3);
  });
  it("does not read a grant's allowed stations: the sheet never draws them", () => {
    const read = optionsReader(
      options([
        grant(
          0,
          rep(502, (i) => `gs-${i}`),
        ),
      ]),
    );
    expect(Object.keys(read.grants[0] ?? {})).not.toContain("allowed_stations");
  });
});

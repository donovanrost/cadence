import { describe, expect, it } from "vite-plus/test";
import { decode, decoders } from "@/api";
import { profileDetailReader, profilesReader, rule } from "./api.ts";

// QA-2416 (R127): lists that grow with profiles, routing and history thin out past their cap.
const many = <T>(n: number, make: (i: number) => T) => Array.from({ length: n }, (_, i) => make(i));
const protocols = {
  downlink: { value: "tm", label: "CCSDS TM" },
  uplink: { value: "tc", label: "CCSDS TC" },
  packet: { value: "space_packet", label: "CCSDS Space Packet" },
};

describe("profile lists past their cap", () => {
  it("reads the first profiles and counts the rest", () => {
    const r = decode(profilesReader, {
      profiles: many(1_004, (i) => ({
        id: `p${i}`,
        name: `Profile ${i}`,
        version: 1,
        downlink_protocol: protocols.downlink,
        uplink_protocol: protocols.uplink,
        packet_protocol: protocols.packet,
        catalog_revision: null,
        spacecraft_count: 1,
        spacecraft_on_older_versions: 0,
      })),
    });
    if (!r.ok) throw r.error;
    expect(r.value).toHaveLength(1_000);
    expect(decoders.omittedOf(r.value)).toBe(4);
  });

  it("reads the first extra routes and versions of a profile and counts the rest", () => {
    const r = decode(profileDetailReader, {
      profile: {
        id: "type_1",
        name: "Earendil Block 1",
        version: 4,
        catalog_revision: null,
        protocols,
        last_change: null,
      },
      inherit_count: 1,
      on_older_versions: 0,
      override_count: 0,
      sections: [],
      applications: null,
      rules: many(32, (i) => ({
        id: `r${i}`,
        label: `Rule ${i}`,
        name_template: "x",
        enabled: true,
        stations: [],
        legs: [],
        route_count: 0,
        samples: [],
      })),
      extra_routes: many(5_002, (i) => ({
        spacecraft: { id: `sc${i}`, name: `S${i}`, scid: null },
        route_id: `rt${i}`,
        name: "route",
        station: null,
        legs: [],
      })),
      routing_model: "profile",
      versions: many(501, (i) => ({
        version: i + 1,
        created_at: "2026-11-10T01:00:00Z",
        actor: null,
      })),
    });
    if (!r.ok) throw r.error;
    expect(r.value.rules).toHaveLength(32);
    expect(r.value.extra_routes).toHaveLength(5_000);
    expect(decoders.omittedOf(r.value.extra_routes ?? [])).toBe(2);
    expect(r.value.versions).toHaveLength(500);
    expect(decoders.omittedOf(r.value.versions)).toBe(1);
  });

  // QA-2416 (R133): the server bounds both (routing_rule.ex:25-26), so a longer list is a
  // contract break the reader refuses, never a silent cut that the editor would then save.
  it("refuses more than 64 stations in a rule", () => {
    const station = (i: number) => ({
      id: `gs${i}`,
      code: null,
      name: `S${i}`,
      transport_id: null,
    });
    const base = {
      id: "r1",
      label: "Rule",
      name_template: "x",
      enabled: true,
      stations: many(64, station),
      legs: [],
      route_count: 0,
      samples: [],
    };
    expect(decode(rule, base).ok).toBe(true);
    const long = decode(rule, { ...base, stations: many(65, station) });
    expect(long.ok ? "" : long.error.message).toContain("at most 64 items");
  });
});

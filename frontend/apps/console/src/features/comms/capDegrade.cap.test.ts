import { describe, expect, it, vi } from "vite-plus/test";
import { decode, decoders as d } from "@/api";
import { providerOptionsReader, routingGroupsReader, transportsReader } from "./api.ts";

/** QA-2416: a list that grows past its cap thins to the first items; it never fails the read. */
const id = (n: number) => `0193a000-0000-7000-8000-${String(n).padStart(12, "0")}`;

const transport = (n: number) => ({
  id: id(n),
  display_name: `T${n}`,
  version: 1,
  origin: "direct",
  transport_kind: "tcp",
  direction_capability: "inbound",
  lifecycle_state: "active",
  station: null,
  routing_rule_count: 0,
});

const group = (n: number) => ({
  transport: { id: id(n), name: `T${n}` },
  direction: "inbound",
  role: "primary",
  enabled_count: 1,
  disabled_count: 0,
  spacecraft_count: 1,
});

const choice = (n: number) => ({ id: `p${n}`, version: 1, name: `P${n}` });

describe("comms lists past their cap", () => {
  it("reads the first 5000 transports and counts the rest", () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const transports = Array.from({ length: 5_003 }, (_, n) => transport(n));
    const r = decode(transportsReader, { transports });
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.value.transports).toHaveLength(5_000);
      expect(d.omittedOf(r.value.transports)).toBe(3);
    }
    warn.mockRestore();
  });

  it("reads the first 5000 routing groups and counts the rest", () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const groups = Array.from({ length: 5_002 }, (_, n) => group(n));
    const r = decode(routingGroupsReader, { groups });
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.value.groups).toHaveLength(5_000);
      expect(d.omittedOf(r.value.groups)).toBe(2);
    }
    warn.mockRestore();
  });

  it("reads the first 200 providers of the options", () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const providers = Array.from({ length: 205 }, (_, n) => choice(n));
    const r = decode(providerOptionsReader, {
      providers,
      services: [],
      deliveries: [],
      preview: null,
      errors: [],
    });
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.value.providers).toHaveLength(200);
      expect(d.omittedOf(r.value.providers)).toBe(5);
    }
    warn.mockRestore();
  });
});

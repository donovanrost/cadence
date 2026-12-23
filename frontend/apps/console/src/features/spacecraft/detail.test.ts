import { describe, expect, it, vi } from "vite-plus/test";
import { decode } from "@/api";
import { detailReader } from "./api/index.ts";
import { identityFacts } from "./detail.ts";

const body = (extra: Record<string, unknown> = {}) => ({
  spacecraft: {
    id: "sc-1",
    name: "EARENDIL-312",
    scid: 312,
    norad_id: null,
    plane: 13,
    slot: 12,
    last_received_at: null,
  },
  profile: { id: "p-1", name: "Block 1", version: 3, latest_version: 4 },
  managed_source_endpoint: {
    id: "spacecraft_runtime:sc-1",
    exists: true,
    source_ref: "EARENDIL-312",
  },
  configuration: null,
  routing_rules: [
    {
      id: "r-1",
      name: "Primary downlink",
      purpose: "TM",
      direction: "inbound",
      role: "primary",
      enabled: true,
      active: true,
      transport: { id: "t-1", name: "Svalbard X-band" },
    },
  ],
  telemetry: "ok",
  readiness: {
    ready: true,
    checks: [
      { key: "identity", status: "ready", title: "SCID 312", body: "Has a SCID." },
      { key: "telemetry", status: "blocker", title: "Never heard", body: "Informational." },
    ],
  },
  ...extra,
});

describe("detailReader", () => {
  it("decodes the detail; telemetry doesn't gate readiness", () => {
    expect(decode(detailReader, body()).ok).toBe(true);
  });

  it("takes the server's ready as is; a disagreement with the checks is not a failed read (qa 11-13)", () => {
    const result = decode(
      detailReader,
      body({
        readiness: {
          ready: false,
          checks: [
            { key: "profile", status: "caution", title: "Block 1 v1", body: "v6 is latest." },
          ],
        },
      }),
    );
    expect(result.ok && result.value.readiness.ready).toBe(false);
  });

  it("reads the managed source endpoint: its id, whether it exists, and the provider name or null (#1201)", () => {
    const set = decode(detailReader, body());
    expect(set.ok && set.value.managed_source_endpoint).toEqual({
      id: "spacecraft_runtime:sc-1",
      exists: true,
      source_ref: "EARENDIL-312",
    });
    const unset = decode(
      detailReader,
      body({
        managed_source_endpoint: {
          id: "spacecraft_runtime:sc-1",
          exists: false,
          source_ref: null,
        },
      }),
    );
    expect(unset.ok && unset.value.managed_source_endpoint).toEqual({
      id: "spacecraft_runtime:sc-1",
      exists: false,
      source_ref: null,
    });
    expect(decode(detailReader, body({ managed_source_endpoint: undefined })).ok).toBe(false);
    expect(
      decode(
        detailReader,
        body({ managed_source_endpoint: { id: "spacecraft_runtime:sc-1", source_ref: null } }),
      ).ok,
    ).toBe(false);
  });

  it("rejects a configuration value until change sets define it", () => {
    expect(decode(detailReader, body({ configuration: { version: 3 } })).ok).toBe(false);
  });

  it("rejects the requested-but-not-shipped direction names", () => {
    const b = body();
    const rule = b.routing_rules[0];
    if (rule) Object.assign(rule, { direction: "downlink" });
    expect(decode(detailReader, b).ok).toBe(false);
  });
});

describe("Last heard while the history is down (Spacecraft.md, #313)", () => {
  it("reads 'Not known right now', with nothing in brackets", () => {
    const r = decode(detailReader, body({ telemetry: "degraded" }));
    if (!r.ok) throw new Error(r.error.message);
    const facts = JSON.stringify(identityFacts(r.value, new Date("2026-11-19T12:00:00Z")));
    expect(facts).toContain('"value":"Not known right now"');
    expect(facts).not.toContain("history unavailable");
  });

  it("reads a freshness word it doesn't know the same way, never as 'Awaiting first AOS' (QA-2519)", () => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
    const r = decode(detailReader, body({ telemetry: "stale-history" }));
    if (!r.ok) throw new Error(r.error.message);
    const facts = JSON.stringify(identityFacts(r.value, new Date("2026-11-19T12:00:00Z")));
    expect(facts).toContain('"value":"Not known right now"');
    expect(decode(detailReader, body({ telemetry: undefined })).ok).toBe(false);
  });
});

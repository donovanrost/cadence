import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode, missionId } from "@/api/index.ts";
import { omittedOf } from "@/api/decode.ts";
import { intervalsReader } from "./api.ts";
import { fetchConfiguration } from "./configuration/api.ts";
import { fetchCoverage } from "./passes/api.ts";
import { fetchSpacecraftUplink } from "./uplink/api.ts";

/** QA-2416 (R127): Investigate's lists that grow with history or with a craft's setup are cut, not refused. */
const many = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));
afterEach(() => vi.unstubAllGlobals());
const answer = (body: unknown) =>
  vi.stubGlobal("fetch", () => Promise.resolve(Response.json({ data: body })));
const m = missionId("m-1");
const craft = { id: "spacecraft-1", name: "EARENDIL-001", scid: null };

describe("Investigate readers past their caps", () => {
  it("a limit-interval read with more than 1,000 intervals keeps the first 1,000 and counts the rest", () => {
    const interval = (i: number) => ({
      from: "2026-11-08T00:00:00Z",
      to: null,
      limit_set_name: "DEFAULT",
      limit_definition_id: `def-${i}`,
      limit_definition_version: 1,
      scope: { type: "mission", ref: null },
      thresholds: { red_low: 1, yellow_low: null, yellow_high: null, red_high: null },
    });
    const r = decode(intervalsReader, {
      point_id: "EPS.VBAT",
      spacecraft_id: null,
      from: "2026-11-08T00:00:00Z",
      to: "2026-11-09T00:00:00Z",
      intervals: many(1_004, interval),
      truncated: false,
    });
    expect(r.ok ? "" : r.error.message).toBe("");
    if (!r.ok) return;
    expect(r.value.intervals).toHaveLength(1_000);
    expect(omittedOf(r.value.intervals)).toBe(4);
  });

  it("an uplink lane with more than 1,000 queued and 1,000 released keeps the first of each", async () => {
    answer({
      spacecraft: craft,
      route: null,
      now: null,
      next_passes: [],
      queue: many(1_003, (i) => ({
        position: i,
        request_id: `rq-${i}`,
        command_id: "c-1",
        command_name: null,
        arguments_json: null,
        group: null,
        not_before: null,
        expires_at: null,
        queued_at: "2026-11-08T00:00:00Z",
      })),
      waits_for: null,
      released: many(1_002, (i) => ({
        request_id: `rl-${i}`,
        command_name: null,
        group: null,
        released_at: "2026-11-08T00:00:00Z",
        contact_id: null,
        verification_state: null,
      })),
    });
    const r = await fetchSpacecraftUplink(m, "spacecraft-1");
    expect(r.ok ? "" : JSON.stringify(r.error)).toBe("");
    if (!r.ok) return;
    expect(r.value.queue).toHaveLength(1_000);
    expect(omittedOf(r.value.queue)).toBe(3);
    expect(r.value.released).toHaveLength(1_000);
    expect(omittedOf(r.value.released)).toBe(2);
  });

  it("a craft with more than 50 contact rules keeps the first 50 and counts the rest", async () => {
    answer({
      observed_at: "2026-11-08T00:00:00Z",
      coverage: {
        last_contact: null,
        next_contact: null,
        passes_next_24h: 0,
        longest_gap: null,
        none_within_6h: false,
        contact_rule: {
          state: "met",
          have: 1,
          need: 1,
          rules: many(53, (i) => ({
            requirement_id: `req-${i}`,
            text: null,
            have: 1,
            need: 1,
            met: true,
          })),
        },
      },
      queued: {},
    });
    const r = await fetchCoverage(m, "spacecraft-1");
    expect(r.ok ? "" : JSON.stringify(r.error)).toBe("");
    if (!r.ok) return;
    expect(r.value.coverage.contact_rule.rules).toHaveLength(50);
    expect(omittedOf(r.value.coverage.contact_rule.rules)).toBe(3);
  });

  it("a craft with more than 500 overrides, 200 routing rules and 500 pending changes keeps the first of each", async () => {
    answer({
      spacecraft: {
        id: "spacecraft-1",
        name: "EARENDIL-001",
        scid: null,
        norad_id: null,
        plane: null,
        slot: null,
        archived: null,
      },
      profile: null,
      catalog: { running: null, profile: null },
      overrides: many(503, (i) => ({
        section: null,
        path: `p.${i}`,
        label: null,
        unit: null,
        profile_value_json: null,
        spacecraft_value_json: null,
        reason: null,
        set_at: null,
        actor: null,
      })),
      routing_rules: many(204, (i) => ({
        id: `rule-${i}`,
        name: null,
        purpose: null,
        direction: null,
        role: null,
        enabled: true,
        active: true,
        transport: null,
        station: null,
      })),
      pending: [
        {
          change_set_id: "cs-1",
          state: "open",
          base_revision: 3,
          changes: many(503, (i) => ({
            id: `ch-${i}`,
            summary: "Edit",
            author: { kind: "user", id: "u-1", name: "Mira K." },
            staged_at: "2026-11-08T00:00:00Z",
            source: null,
            state: "staged",
            ops: [],
          })),
        },
      ],
      recent_revisions: [],
    });
    const r = await fetchConfiguration(m, "spacecraft-1");
    expect(r.ok ? "" : JSON.stringify(r.error)).toBe("");
    if (!r.ok) return;
    expect(r.value.overrides).toHaveLength(500);
    expect(omittedOf(r.value.overrides)).toBe(3);
    expect(r.value.routing_rules).toHaveLength(200);
    expect(omittedOf(r.value.routing_rules)).toBe(4);
    expect(r.value.pending[0]?.changes).toHaveLength(500);
    expect(omittedOf(r.value.pending[0]?.changes ?? [])).toBe(3);
  });
});

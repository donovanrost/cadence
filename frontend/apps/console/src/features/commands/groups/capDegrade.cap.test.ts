import { describe, expect, it, vi } from "vite-plus/test";
import { decode, decoders as d } from "@/api";
import { commandArgumentReader, commandDetail } from "../api.ts";
import { targetQueryReader } from "../compose/saved.ts";
import { targetEndpointsReader } from "./api/endpoints.ts";
import { evidence, verifierGroupReader } from "./api/preflight.ts";
import { resultReader } from "./api/release.ts";
import { seriesReader } from "./api/series.ts";
import { eventReader } from "./api/targetsEvents.ts";
import { resolvedArgumentsReader } from "./resolved.ts";

/**
 * QA-2416: a list the server can grow past a reader's old cap must not fail the read. Where the
 * server bounds it (a request's 5,000 targets, a group's 20,000 members, a value list's 4,096
 * entries) the cap now sits at that bound; where nothing bounds it the reader cuts and counts.
 */
const id = (n: number) => `0193a000-0000-7000-8000-${String(n).padStart(12, "0")}`;
const ids = (n: number) => Array.from({ length: n }, (_, i) => id(i));
const quiet = () => vi.spyOn(console, "warn").mockImplementation(() => {});

describe("command lists bounded by the request and the group", () => {
  it("reads a release naming every member of a 20,000-member group", () => {
    const r = decode(resultReader, {
      command_group_id: id(1),
      outcome: "released",
      released_entry_ids: ids(1_001),
      not_attempted_entry_ids: ids(1_001),
      stopped: null,
      refused: null,
    });
    expect(r.ok).toBe(true);
  });

  it("reads an abort that left more than 5,000 requests running", () => {
    const r = decode(eventReader, {
      id: id(1),
      kind: "aborted",
      actor: null,
      at: "2026-12-19T00:00:00Z",
      payload: { already_started: ids(5_001), released_entry_ids: ids(1_001) },
    });
    expect(r.ok).toBe(true);
  });

  it("reads a saved draft naming more than 1,000 explicit targets", () => {
    const r = decode(targetQueryReader, {
      plane: null,
      profile: null,
      states: [],
      explicit: ids(1_001),
    });
    expect(r.ok).toBe(true);
  });

  it("reads verifier groups of one catalog revision per target", () => {
    const revisions = Array.from({ length: 101 }, (_, n) => ({ number: n, label: null }));
    const r = decode(verifierGroupReader, {
      verifiers: [],
      catalog_revisions: revisions,
      spacecraft_ids: ids(101),
    });
    expect(r.ok).toBe(true);
  });

  it("reads one resolved argument per argument of a command", () => {
    const one = (n: number) => ({
      name: `a${n}`,
      entered_value_json: null,
      resolved_value_json: "1",
      sent_value_json: null,
      unit: null,
      source: "entered",
      spacecraft_ids: null,
    });
    const r = decode(
      resolvedArgumentsReader,
      Array.from({ length: 1_001 }, (_, n) => one(n)),
    );
    expect(r.ok).toBe(true);
  });
});

describe("command definitions bounded by the wire encoding", () => {
  const argument = (choices: number, hazardous: number) => ({
    id: id(1),
    name: "mode",
    description: null,
    type: "enumerated",
    required: true,
    default_value_json: null,
    fixed_value_json: null,
    hazardous_values_json: Array.from({ length: hazardous }, (_, n) => `${n}`),
    choices: Array.from({ length: choices }, (_, n) => ({ label: `c${n}`, value_json: `${n}` })),
    valid_range: null,
    unit: null,
  });

  it("reads an enumeration of 4,096 choices", () => {
    expect(decode(commandArgumentReader, argument(4_096, 101)).ok).toBe(true);
  });

  it("reads a command with more than 200 arguments and the most verifiers a command may have (64)", () => {
    const verifier = (n: number) => ({
      id: id(n),
      name: `v${n}`,
      phase: "completion",
      timeout_ms: null,
    });
    const r = decode(commandDetail, {
      id: id(1),
      name: "SET_MODE",
      display_name: null,
      description: null,
      subsystem: null,
      group: null,
      significance: null,
      critical: false,
      hazardous: false,
      second_go_required: false,
      argument_count: 201,
      opcode_json: null,
      apid: null,
      release_policy_hint: null,
      arguments: Array.from({ length: 201 }, (_, n) => ({ ...argument(0, 0), id: id(n) })),
      verifiers: Array.from({ length: 64 }, (_, n) => verifier(n)),
    });
    expect(r.ok).toBe(true);
  });
});

describe("evidence and routes that grow with open work", () => {
  it("does not read the conflicting request ids of a check: it says the count", () => {
    const r = decode(evidence, { count: 5_002, command_request_ids: ids(5_002) });
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.value.count).toBe(5_002);
      expect(Object.keys(r.value)).not.toContain("command_request_ids");
    }
  });

  it("reads the first 100 competing routes and 50 endpoints of a target", () => {
    const warn = quiet();
    const route = (n: number) => ({ id: id(n), name: null, direction: null, profile_id: null });
    const endpoint = (n: number) => ({ id: id(n), name: null, scid: null, managed: false });
    const r = decode(targetEndpointsReader, {
      spacecraft_id: id(1),
      resolved_source_endpoint_id: null,
      failure: null,
      routes: Array.from({ length: 103 }, (_, n) => route(n)),
      endpoints: Array.from({ length: 52 }, (_, n) => endpoint(n)),
    });
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.value.routes).toHaveLength(100);
      expect(d.omittedOf(r.value.routes)).toBe(3);
      expect(d.omittedOf(r.value.endpoints)).toBe(2);
    }
    warn.mockRestore();
  });

  it("reads the first 50 verifier points of a series and counts the rest", () => {
    const warn = quiet();
    const point = (n: number) => ({
      point_id: `p${n}`,
      name: `P${n}`,
      verifier_name: "Mode applied",
      position: 0,
      spacecraft_ids: [],
    });
    const r = decode(seriesReader, {
      verifier: null,
      point: null,
      commanded: null,
      band: null,
      window: null,
      targets: [],
      target_count: 0,
      truncated: false,
      summary: { met: 0, not_met: 0, pending: 0 },
      points: Array.from({ length: 53 }, (_, n) => point(n)),
    });
    expect(r.ok).toBe(true);
    if (r.ok && r.value.points) {
      expect(r.value.points).toHaveLength(50);
      expect(d.omittedOf(r.value.points)).toBe(3);
    }
    warn.mockRestore();
  });
});

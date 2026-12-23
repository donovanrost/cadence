import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api/index.ts";
import { actionQueueReader, presentQueue } from "./actionQueue.ts";

/** #1211 (#1238; ops.md §attention relay_refusal): relay refusals as Now's own queue rows. */
const NOW = new Date("2026-11-28T19:45:00Z");
const member = (n: number) => ({
  id: `sc-${n}`,
  name: `EARENDIL-${n}`,
  scid: n,
  plane: null,
  stale: false,
  last_received_at: null,
  violating_points: null,
  value: null,
  first_crossed_at: null,
  episode_id: null,
  status: null,
  assignee: null,
  acknowledged_by: null,
});
const item = (cause: string, count: number, o: Record<string, unknown> = {}) => ({
  id: `attention:relay_refusal:ep-relay-3:${cause}`,
  priority: 2,
  kind: "attention",
  state: "caution",
  source: "relay_refusal",
  acknowledged: null,
  since: "2026-11-28T19:05:00Z",
  due_at: null,
  count: 1,
  member_count: 1,
  spacecraft: Array.from({ length: Math.min(count, 10) }, (_, i) => member(i + 1)),
  point: null,
  condition: null,
  plane: null,
  command: null,
  outcome: null,
  command_requests: [],
  finding: null,
  attention: {
    id: `relay_refusal:ep-relay-3:${cause}`,
    source: "relay_refusal",
    conflict: cause,
    state: "open",
    acknowledged_by: null,
    contact_id: null,
    station: null,
    // The queue's attention builder sends these on every item (attention_items.ex), null here.
    provider: null,
    starts_at: null,
    raised_at: "2026-11-28T19:05:00Z",
    provider_message: null,
    resolution: null,
    relay: { id: "ep-relay-3", label: "RELAY-3 downlink" },
    spacecraft_count: count,
    refusals: 412,
    last_refused_at: "2026-11-28T19:40:00Z",
    receipts: "ok",
    truncated: false,
    ...o,
  },
});
const rowOf = (cause: string, count: number, o: Record<string, unknown> = {}) => {
  const r = decode(actionQueueReader, {
    observed_at: NOW.toISOString(),
    stale_after_s: 900,
    failure_lookback_s: 86400,
    counts: { p1: 0, p2: 1, p3: 0, spacecraft_p1: 0 },
    items: [item(cause, count, o)],
  });
  if (!r.ok) throw new Error(r.error.message);
  return presentQueue(r.value, NOW, "EARENDIL")[0];
};

describe("relay refusals in Now (#1211)", () => {
  it("is one row per relay and cause, counting the craft, to Telemetry › Protocol", () => {
    const row = rowOf("partition_not_running", 40);
    expect(row?.title).toBe("Telemetry from 40 spacecraft isn't getting through RELAY-3 downlink");
    expect(row?.sentence).toBe(
      "Their partitions aren't running. Raw evidence is kept and can be replayed.",
    );
    expect(row?.meta).toBe("SINCE 19:05Z · LAST 19:40Z");
    expect(row?.action).toEqual({
      label: "Open in Protocol",
      to: { name: "ops.protocol", query: { kind: "relay_origin_unavailable" } },
    });
    expect(row?.priority).toBe(2);
  });

  it("names one craft by name and SCID, in one craft's words", () => {
    const row = rowOf("circuit_open", 1);
    expect(row?.title).toBe(
      "Telemetry from EARENDIL-1 (SCID 1) isn't getting through RELAY-3 downlink",
    );
    expect(row?.sentence).toMatch(/^Cadence had already stopped trying its partition\./);
  });

  it("never reads as current when it can't know, and says an unknown cause honestly", () => {
    const row = rowOf("disk_full", 3, { receipts: "degraded", truncated: true });
    expect(row?.sentence).toBe(
      "Refused for a reason Cadence doesn't recognize. Raw evidence is kept and can be replayed. May be out of date: Cadence couldn't read when these spacecraft were last heard. More than 200 are refused; the list is cut.",
    );
  });
});

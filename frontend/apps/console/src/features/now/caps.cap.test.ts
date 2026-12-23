import { describe, expect, it } from "vite-plus/test";
import { decode, omittedOf } from "@/api/decode.ts";
import { actionQueueReader } from "./actionQueue.ts";
import { attentionReader } from "./attention.ts";
import { changeSetReader } from "./changeSet.ts";
import { stationIssueReader } from "./sources.ts";

/** QA-2416 (R127): Now's lists that grow with the fleet or with people are cut at their cap, not refused. */
const many = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));
const read = <T>(reader: Parameters<typeof decode<T>>[0], raw: unknown): T => {
  const r = decode(reader, raw);
  if (!r.ok) throw new Error(r.error.message);
  return r.value;
};
const attention = (extra: Record<string, unknown>) => ({
  id: "a-1",
  source: "mission_runtime",
  conflict: null,
  state: "open",
  acknowledged_by: null,
  contact_id: null,
  station: null,
  provider: null,
  starts_at: null,
  raised_at: "2026-11-17T03:10:00Z",
  provider_message: null,
  resolution: null,
  ...extra,
});
const person = (i: number) => ({ kind: "user", id: `u-${i}`, name: `Person ${i}` });
const craft = (i: number) => ({ id: `spacecraft-${i}`, name: `EARENDIL-${i}`, scid: null });

describe("Now readers past their caps", () => {
  it("an activation naming more than 10,000 spacecraft keeps the first and counts the rest", () => {
    const a = read(
      attentionReader,
      attention({
        spacecraft_ids: many(10_003, (i) => `spacecraft-${i}`),
        spacecraft_count: 10_003,
      }),
    );
    expect(a.spacecraft_ids).toHaveLength(10_000);
    expect(omittedOf(a.spacecraft_ids ?? [])).toBe(3);
  });

  it("a listener shared with more than 1,000 other contacts keeps the first and counts the rest", () => {
    const a = read(attentionReader, attention({ shared_with: many(1_004, (i) => `rc-${i}`) }));
    expect(a.shared_with).toHaveLength(1_000);
    expect(omittedOf(a.shared_with ?? [])).toBe(4);
  });

  it("a plan with more than 200 possible approvers keeps the first and counts the rest", () => {
    const a = read(
      attentionReader,
      attention({ source: "plan_coverage", day: "2026-11-16", approvers: many(205, person) }),
    );
    expect(a.approvers).toHaveLength(200);
    expect(omittedOf(a.approvers ?? [])).toBe(5);
  });

  it("a replay conflict affecting more than 10,000 spacecraft keeps the first and counts the rest", () => {
    const a = read(
      attentionReader,
      attention({
        source: "replay_conflict",
        conflict: "replay_id_conflict",
        path: "processing",
        affected_spacecraft: many(10_002, craft),
      }),
    );
    expect(a.affected_spacecraft).toHaveLength(10_000);
    expect(omittedOf(a.affected_spacecraft ?? [])).toBe(2);
  });

  it("a change set with more than 100 authors keeps the first and counts the rest", () => {
    const set = read(changeSetReader, {
      id: "cs-1",
      state: "open",
      staged_count: 3,
      base_revision: 6,
      opened_at: null,
      oldest_staged_at: null,
      submitted_at: null,
      authors: many(104, person),
    });
    expect(set.authors).toHaveLength(100);
    expect(omittedOf(set.authors)).toBe(4);
  });

  it("a station window affecting more than 1,000 passes keeps the first and counts the rest", () => {
    const issue = read(stationIssueReader, {
      station: { ref: "svb", id: "st-1", code: "SVB-1", name: "Svalbard" },
      window: {
        id: "w-1",
        kind: "outage",
        starts_at: "2026-11-17T03:00:00Z",
        ends_at: null,
        source: null,
      },
      affected: many(1_003, (i) => ({
        reservation_id: `r-${i}`,
        spacecraft_id: `sc-${i}`,
        aos: "2026-11-17T04:00:00Z",
      })),
    });
    expect(issue.affected).toHaveLength(1_000);
    expect(omittedOf(issue.affected)).toBe(3);
  });

  it("a queue item with more than 100 missed passes stays in the queue with the first 100", () => {
    const queue = read(actionQueueReader, {
      observed_at: "2026-11-08T02:41:17Z",
      stale_after_s: 900,
      failure_lookback_s: 86400,
      counts: { p1: 0, p2: 1, p3: 0, spacecraft_p1: 0 },
      items: [
        {
          id: "missed_pass:sc-1",
          priority: 2,
          kind: "missed_pass",
          state: "caution",
          source: null,
          acknowledged: null,
          since: null,
          due_at: null,
          count: 105,
          member_count: 0,
          spacecraft: [],
          point: null,
          condition: null,
          plane: null,
          command: null,
          outcome: null,
          command_requests: [],
          finding: null,
          missed_passes: many(105, (i) => ({
            reservation_id: `r-${i}`,
            station: { ref: "svb", id: "st-1", code: "SVB-1", name: "Svalbard" },
            planned_aos: "2026-11-10T02:21:00Z",
            outcome: "missed",
            cause: null,
            owner: null,
          })),
        },
      ],
    });
    expect(queue.unshown).toEqual([]);
    expect(queue.items).toHaveLength(1);
    const passes = queue.items[0]?.missed_passes ?? [];
    expect(passes).toHaveLength(100);
    expect(omittedOf(passes)).toBe(5);
  });
});

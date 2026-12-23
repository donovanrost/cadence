import { describe, expect, it } from "vite-plus/test";
import { decoders, missionId as missionIdReader } from "@/api/index.ts";
import { fetchSummary } from "./api.ts";

// QA-2416 (R127): the review's station, cause, plan and provider lines grow with the span and the
// ground network. Past their caps each is read to its first lines and counts the rest.
const many = <T>(n: number, make: (i: number) => T) => Array.from({ length: n }, (_, i) => make(i));
const provider = { id: "p", name: "Demo" };
const payload = (extra: Record<string, unknown>) => ({
  from: "2026-11-03T00:00:00.000Z",
  to: "2026-11-10T00:00:00.000Z",
  planned: 1,
  realized: 1,
  partial: 0,
  missed: 0,
  canceled: 0,
  pending_count: 0,
  realized_ratio: 1,
  threshold: 0.95,
  target: 0.98,
  provisional: false,
  missed_by_owner: {},
  partial_by_owner: {},
  by_station: [],
  by_cause: [],
  plans: [],
  freshness: [],
  ...extra,
});

async function read(body: unknown) {
  const original = globalThis.fetch;
  globalThis.fetch = (async () =>
    new Response(JSON.stringify({ data: body }), { status: 200 })) as typeof fetch;
  try {
    const r = await fetchSummary(
      { missionId: missionIdReader("m"), day: "2026-11-09", span: "week" },
      new AbortController().signal,
    );
    if (!r.ok) throw new Error(JSON.stringify(r.error));
    return r.value;
  } finally {
    globalThis.fetch = original;
  }
}

describe("the review summary past its caps", () => {
  it("reads the first lines of each list and counts the rest", async () => {
    const s = await read(
      payload({
        by_station: many(1_002, (i) => ({
          station: { ref: `s${i}`, id: `s${i}`, code: null, name: `S${i}` },
          provider,
          planned: 1,
          realized: 1,
          partial: 0,
          missed: 0,
          failed: 0,
          canceled: 0,
          planned_seconds: 1,
          flown_seconds: 1,
        })),
        by_cause: many(203, (i) => ({
          cause: `c${i}`,
          cause_source: "provider",
          owner: "provider",
          missed: 1,
          partial: 0,
        })),
        plans: many(104, (i) => ({ id: `p${i}`, version: 1 })),
        freshness: many(102, () => ({
          provider,
          last_report_at: null,
          pending_reports: 0,
          oldest_pending_los: null,
          cursor_healthy: null,
        })),
      }),
    );
    expect(s.by_station).toHaveLength(1_000);
    expect(decoders.omittedOf(s.by_station)).toBe(2);
    expect(s.by_cause).toHaveLength(200);
    expect(decoders.omittedOf(s.by_cause)).toBe(3);
    expect(s.plans).toHaveLength(100);
    expect(decoders.omittedOf(s.plans)).toBe(4);
    expect(s.freshness).toHaveLength(100);
    expect(decoders.omittedOf(s.freshness)).toBe(2);
  });
});

import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { missionId as missionIdReader } from "@/api/index.ts";
import { fetchSummary, type ReviewSummary } from "./api.ts";
import { freshnessMeta, reviewTitle } from "./format.ts";
import ReviewStrip from "./ReviewStrip.vue";

// QA-2416 (R131): the strip sums the station lines; past the reader's 1,000 it must say the sum is
// a floor, and the plan and provider counts must add the lines the reader left out.
const many = <T>(n: number, make: (i: number) => T) => Array.from({ length: n }, (_, i) => make(i));
const provider = { id: "p", name: "Demo" };
const station = (i: number) => ({
  station: { ref: `s${i}`, id: `s${i}`, code: null, name: `S${i}` },
  provider,
  planned: 1,
  realized: 1,
  partial: 0,
  missed: 0,
  failed: 0,
  canceled: 0,
  planned_seconds: 600,
  flown_seconds: 600,
});
const body = (stations: number, plans: number, freshness: number) => ({
  from: "2026-11-03T00:00:00.000Z",
  to: "2026-11-10T00:00:00.000Z",
  planned: stations,
  realized: stations,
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
  by_station: many(stations, station),
  by_cause: [],
  plans: many(plans, (i) => ({ id: `p${i}`, version: 1 })),
  freshness: many(freshness, () => ({
    provider,
    last_report_at: null,
    pending_reports: 0,
    oldest_pending_los: null,
    cursor_healthy: true,
  })),
});

async function read(data: unknown): Promise<ReviewSummary> {
  const original = globalThis.fetch;
  globalThis.fetch = (async () =>
    new Response(JSON.stringify({ data }), { status: 200 })) as typeof fetch;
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

describe("the review strip past 1,000 stations", () => {
  it("reads the minutes flown whole when no line was left out", async () => {
    const w = mount(ReviewStrip, { props: { summary: await read(body(3, 1, 1)) } });
    expect(w.text()).toContain("30 min");
    expect(w.text()).not.toContain("At least");
  });

  it("says the minutes are at least what the first 1,000 stations flew, and how many were left out", async () => {
    const w = mount(ReviewStrip, { props: { summary: await read(body(1_002, 1, 1)) } });
    const text = w.text();
    expect(text).toContain("At least 10,000 min");
    expect(text).toContain("first 1,000 of 1,002 stations");
    expect(text).not.toContain("of 10,000 min planned");
  });

  it("counts the plans and providers the reader left out in the title and the freshness line", async () => {
    const s = await read(body(2, 104, 102));
    expect(reviewTitle(s)).toBe("Pass review · 104 plans · 102 providers");
    expect(freshnessMeta(s)).toContain("of the first 100 of 102 providers");
  });
});

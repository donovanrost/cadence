import { describe, expect, it } from "vite-plus/test";
import { measuredOf, reportOf, requestSummary, visitRecord } from "./fixtures.ts";
import { compactVisit, groupMessages, renderMarkdown, summarise } from "./report.ts";

const over = {
  check: "warmReady",
  value: 900,
  limit: 800,
  status: "over",
  message: "warmReady 900 > 800",
} as const;

describe("summarise", () => {
  it("counts offenders, known findings and per-class distributions", () => {
    const visits = [
      visitRecord({ id: "a", warm: 100 }),
      visitRecord({ id: "b", warm: 900, checks: [over] }),
      visitRecord({ id: "c", warm: 200, checks: [{ ...over, status: "known", finding: "QA-9" }] }),
    ];
    const s = summarise(visits);
    expect(s).toMatchObject({ visits: 3, over: 1, known: 1, ok: 1, stale: 0 });
    expect(s.offenders.map((o) => o.visit)).toEqual(["b"]);
    expect(s.byClass).toEqual([
      {
        class: "ops",
        visits: 3,
        warmMedianMs: 200,
        warmP95Ms: 900,
        warmMaxMs: 900,
        coldMedianMs: 400,
        coldMaxMs: 1800,
      },
    ]);
  });
});

describe("compactVisit", () => {
  it("drops the per-load detail, which is raw data kept outside git", () => {
    const v = visitRecord();
    const full = { ...v, measured: { ...measuredOf(v), loads: [] } };
    expect(compactVisit(full)["measured"]).not.toHaveProperty("loads");
    expect(compactVisit(full)["id"]).toBe(v.id);
  });
});

describe("groupMessages", () => {
  it("makes the same cause across visits one row", () => {
    const a = visitRecord({ id: "a" });
    const mk = (id: string, msg: string) => ({
      ...visitRecord({ id }),
      measured: { ...measuredOf(a), rendering: [msg] },
    });
    const groups = groupMessages(
      [
        mk("a", 'undefined in text at http://x/console/a: "1"'),
        mk("b", 'undefined in text at http://y/console/a: "1"'),
      ],
      (v) => v.measured?.rendering ?? [],
    );
    expect(groups).toHaveLength(1);
    expect(groups[0]?.visits).toBe(2);
  });
});

describe("renderMarkdown", () => {
  it("states an empty offender list, names what was scaled and prints the comparison last", () => {
    const md = renderMarkdown(reportOf([visitRecord()]), [], "No previous report to compare with.");
    expect(md).toContain("## Offenders\n\nNone.");
    expect(md).toContain("**reference** (500 spacecraft on the server; client scaled to nothing");
    expect(md.trimEnd().endsWith("No previous report to compare with.")).toBe(true);
  });

  it("prints an offender with its blame, slowest request and ids", () => {
    const v = visitRecord({
      id: "slow",
      warm: 900,
      checks: [over],
      stats: {
        blame: "server",
        requests: requestSummary({
          slowest: {
            endpoint: "/missions/:id/x",
            ms: 700,
            ttfbMs: 690,
            status: 200,
            wireBytes: 5,
            requestId: "Freq",
            traceId: null,
            db: "queries=2",
          },
        }),
      },
    });
    const md = renderMarkdown(reportOf([v]), [], "");
    expect(md).toMatch(
      /\| slow \| orgAdmin \| ops \| warmReady \| 900 \| 800 \| server \| \/missions\/:id\/x 700 ms \(queries=2\) \| Freq \|/,
    );
  });

  it("prints the request of the slowest load, so a cold offender names its own", () => {
    const slow = (endpoint: string, ms: number) => ({
      endpoint,
      ms,
      ttfbMs: ms,
      status: 200,
      wireBytes: 5,
      requestId: "Fid",
      traceId: null,
      db: "queries=20",
    });
    const v = visitRecord({
      id: "cold",
      warm: 400,
      checks: [{ ...over, check: "coldReady", value: 3000, limit: 2400 }],
      stats: {
        blame: "neither",
        requests: requestSummary({ slowest: slow("/missions/:id/counts", 372) }),
        slowestLoad: {
          kind: "cold",
          readyMs: 3000,
          chain: ["GET /session"],
          slowest: slow("/missions/:id/contact-planning", 2640),
        },
      },
    });
    expect(summarise([v]).offenders[0]).toMatchObject({
      chain: ["GET /session"],
      slowest: "/missions/:id/contact-planning 2640 ms (queries=20)",
    });
  });
});

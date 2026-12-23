import { describe, expect, it } from "vite-plus/test";
import { decoders as d } from "@/api";
import { planDetailReader } from "./index.ts";

/** QA-2416 (R127): a plan's lists grow with the fleet; past their cap they thin, never fail the read. */

const NO_GAPS = { spacecraft_uncovered: 0, contacts_short: 0, gaps: 0 };
const rep = <T>(n: number, make: (i: number) => T): T[] =>
  Array.from({ length: n }, (_, i) => make(i));
const who = { kind: "user", id: "u1", name: "Ada" };

const plan = (over: Record<string, unknown>) => ({
  id: "p",
  version: 1,
  state: "draft",
  window: { from: null, to: null },
  author: null,
  counts: { passes: 0, minutes: 0, conflicts: 0, unsatisfied: 0 },
  ready_to_approve: false,
  updated_at: "2026-11-10T10:00:00Z",
  passes: [],
  passes_page: { total: 0, offset: 0, limit: 500 },
  demand: { rule_met: 0, rule_total: 0, coverage: NO_GAPS, spacecraft: [], rules: [] },
  unmet: [],
  conflicts: [],
  ...over,
});

const demand = (over: Record<string, unknown>) => ({
  rule_met: 0,
  rule_total: 0,
  coverage: NO_GAPS,
  spacecraft: [],
  rules: [],
  ...over,
});

const approval = (exceptions: unknown[]) => ({
  decision: "approved",
  actor: who,
  at: "2026-11-10T10:00:00Z",
  reason: null,
  exceptions,
});

const CASES: readonly [
  string,
  number,
  (n: number) => Record<string, unknown>,
  (p: ReturnType<typeof planDetailReader>) => readonly unknown[],
][] = [
  [
    "demand.spacecraft",
    5_000,
    (n) => ({
      demand: demand({
        spacecraft: rep(n, (i) => ({
          spacecraft_id: `sc-${i}`,
          rule_met: true,
          contacts: { have: 1, need: 1 },
          reasons: [],
          longest_gap: null,
        })),
      }),
    }),
    (p) => p.demand.spacecraft,
  ],
  [
    "demand.rules",
    5_000,
    (n) => ({
      demand: demand({
        rules: rep(n, (i) => ({
          requirement_id: `r-${i}`,
          version: 1,
          spacecraft_id: null,
          text: "t",
          source: "requirement",
          window: { from: null, to: null },
        })),
      }),
    }),
    (p) => p.demand.rules,
  ],
  [
    "unmet",
    5_000,
    (n) => ({
      unmet: rep(n, (i) => ({
        requirement_id: `r-${i}`,
        requirement_version: 1,
        spacecraft_id: null,
        why: [],
      })),
    }),
    (p) => p.unmet,
  ],
  [
    "approval.exceptions",
    5_000,
    (n) => ({
      approval: approval(
        rep(n, (i) => ({ requirement_id: `r-${i}`, requirement_version: 1, reason: "ok" })),
      ),
    }),
    (p) => p.approval?.exceptions ?? [],
  ],
  [
    "previous_round.acknowledgements",
    5_000,
    (n) => ({
      previous_round: {
        round: 1,
        version: 1,
        approval: null,
        acknowledgements: rep(n, (i) => ({ requirement_id: `r-${i}`, reason: "ok" })),
      },
    }),
    (p) => p.previous_round?.acknowledgements ?? [],
  ],
  [
    "unconfirmed.passes",
    5_000,
    (n) => ({
      unconfirmed: {
        window_ms: 1,
        booked: n,
        passes: rep(n, (i) => ({
          snapshot_id: `s-${i}`,
          provider: null,
          sent_at: "2026-11-10T10:00:00Z",
        })),
      },
    }),
    (p) => p.unconfirmed?.passes ?? [],
  ],
  [
    "chain",
    100,
    (n) => ({ chain: rep(n, (i) => ({ id: `p-${i}`, version: 1 })) }),
    (p) => p.chain ?? [],
  ],
];

describe("plan detail lists past their cap (QA-2416)", () => {
  it.each(CASES)("%s: reads the first %i and counts the rest", (_name, cap, make, pick) => {
    const read = planDetailReader(plan(make(cap + 3)));
    expect(pick(read)).toHaveLength(cap);
    expect(d.omittedOf(pick(read))).toBe(3);
  });

  it.each(CASES)("%s: at the cap reads whole", (_name, cap, make, pick) => {
    const read = planDetailReader(plan(make(cap)));
    expect(pick(read)).toHaveLength(cap);
    expect(d.omittedOf(pick(read))).toBe(0);
  });
});

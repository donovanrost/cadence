import type { Report, VisitRecord } from "./record.ts";

/**
 * Comparison with a previous report (D1 section 10). A visit regressed when any of these holds; the
 * thresholds are the crawl's own, not P1 targets, so they are not in targets.json:
 *
 * | Signal | Threshold | Why |
 * | warm ready max | up by at least 150 ms and 20% | the laptop's max-of-3 moves that much on noise alone |
 * | becomes an offender | newly over a limit | |
 * | requests.count | up by at least 3 and 25% | a fan-out starts small |
 * | serialDepth | up by 1 | each level is a full round trip on the critical path |
 * | wire bytes | up by 25% and 100 kB | payload is recorded, not targeted |
 * | long task max | up by 50 ms and now above 100 ms | |
 * | errors, rendering, fan-out | any new one (by message) | |
 * | outcome | `ready` to anything else | |
 *
 * A visit that was `noisy` in either report only regresses when the change exceeds twice its
 * spread. Improvements are the mirror image and are listed too, so a repair shows as before/after.
 */
export const WARM_MS = 150;
export const WARM_PCT = 0.2;
export const REQUESTS = 3;
export const REQUESTS_PCT = 0.25;
export const BYTES = 100_000;
export const BYTES_PCT = 0.25;
export const LONG_TASK_UP = 50;
export const LONG_TASK_FLOOR = 100;

export type Change = Readonly<{ visit: string; signal: string; before: string; after: string }>;

export type Comparison = Readonly<{
  refused: string | null;
  regressions: readonly Change[];
  improvements: readonly Change[];
}>;

const keyOf = (v: VisitRecord) => `${v.persona} ${v.id}`;

const messages = (v: VisitRecord): string[] => [
  ...(v.measured?.errors?.console ?? []),
  ...(v.measured?.errors?.page ?? []),
  ...(v.measured?.errors?.failedRequests ?? []),
  ...(v.measured?.rendering ?? []),
  ...(v.wrote ?? []).map((w) => `wrote ${w}`),
  ...(v.measured?.stats.requests?.repeated ?? []).map((r) => `fan-out ${r.endpoint}`),
];

const offends = (v: VisitRecord): boolean =>
  (v.measured?.checks ?? []).some(
    (c) => c.status === "over" || c.status === "over-ceiling" || c.status === "stale",
  );

/** Why two reports cannot be compared, or null. `force` compares anyway (the header then says so). */
export function refusal(next: Report, prev: Report, force: boolean): string | null {
  if (force) return null;
  const a = next.conditions;
  const b = prev.conditions;
  if (a === undefined || b === undefined)
    return "a report without a conditions block (a D2a report)";
  if (a.condition !== b.condition)
    return `different conditions: ${a.condition} against ${b.condition}`;
  if (a.clientScaledTo !== b.clientScaledTo)
    return "one report is client-scaled and the other is not";
  if (a.viewport !== b.viewport) return `different viewports: ${a.viewport} against ${b.viewport}`;
  const sha = (r: Report) =>
    (r.environment as { targets?: { sha256?: string } } | undefined)?.targets?.sha256;
  if (sha(next) !== sha(prev)) return "different targets files (the limits moved)";
  return null;
}

export function compare(next: Report, prev: Report, force = false): Comparison {
  const refused = refusal(next, prev, force);
  if (refused !== null) return { refused, regressions: [], improvements: [] };
  const before = new Map(prev.visits.map((v) => [keyOf(v), v]));
  const regressions: Change[] = [];
  const improvements: Change[] = [];
  const note = (
    list: Change[],
    v: VisitRecord,
    signal: string,
    a: string | number,
    b: string | number,
  ) => list.push({ visit: keyOf(v), signal, before: String(a), after: String(b) });
  for (const v of next.visits) {
    const old = before.get(keyOf(v));
    const now = v.measured?.stats;
    const was = old?.measured?.stats;
    if (old === undefined) continue;
    if (old.outcome === "ready" && v.outcome !== "ready" && v.outcome !== "gated")
      note(regressions, v, "outcome", old.outcome, v.outcome);
    if (now === undefined || was === undefined) continue;
    // A noisy visit moves by twice its spread before it counts.
    const spread = Math.max(now.warm?.spreadPct ?? 0, was.warm?.spreadPct ?? 0) / 100;
    const noise = now.noisy || was.noisy ? 2 * spread : 0;
    const sides = (a: number, b: number, abs: number, rel: number): "up" | "down" | null => {
      const delta = b - a;
      const base = Math.max(a, 1);
      const need = (x: number, y: number) =>
        Math.abs(delta) >= x && Math.abs(delta) / base >= Math.max(y, noise);
      return need(abs, rel) ? (delta > 0 ? "up" : "down") : null;
    };
    const warm = sides(was.warm?.max ?? 0, now.warm?.max ?? 0, WARM_MS, WARM_PCT);
    if (warm !== null)
      note(
        warm === "up" ? regressions : improvements,
        v,
        "warm ready",
        was.warm?.max ?? 0,
        now.warm?.max ?? 0,
      );
    const requests = sides(
      was.requests?.count ?? 0,
      now.requests?.count ?? 0,
      REQUESTS,
      REQUESTS_PCT,
    );
    if (requests !== null)
      note(
        requests === "up" ? regressions : improvements,
        v,
        "requests",
        was.requests?.count ?? 0,
        now.requests?.count ?? 0,
      );
    const depth = (now.requests?.serialDepth ?? 0) - (was.requests?.serialDepth ?? 0);
    if (depth >= 1)
      note(
        regressions,
        v,
        "serial depth",
        was.requests?.serialDepth ?? 0,
        now.requests?.serialDepth ?? 0,
      );
    else if (depth <= -1)
      note(
        improvements,
        v,
        "serial depth",
        was.requests?.serialDepth ?? 0,
        now.requests?.serialDepth ?? 0,
      );
    const bytes = sides(
      was.requests?.wireBytes ?? 0,
      now.requests?.wireBytes ?? 0,
      BYTES,
      BYTES_PCT,
    );
    if (bytes !== null)
      note(
        bytes === "up" ? regressions : improvements,
        v,
        "wire bytes",
        was.requests?.wireBytes ?? 0,
        now.requests?.wireBytes ?? 0,
      );
    const nowLong = now.longTaskMax ?? 0;
    const wasLong = was.longTaskMax ?? 0;
    if (nowLong - wasLong >= LONG_TASK_UP && nowLong > LONG_TASK_FLOOR)
      note(regressions, v, "long task", wasLong, nowLong);
    if (offends(v) && !offends(old)) note(regressions, v, "offender", "ok", "over");
    if (!offends(v) && offends(old)) note(improvements, v, "offender", "over", "ok");
    const known = new Set(messages(old));
    for (const message of messages(v))
      if (!known.has(message)) note(regressions, v, "new message", "-", message.slice(0, 120));
  }
  return { refused: null, regressions, improvements };
}

export function renderComparison(c: Comparison, against: string, forced: boolean): string {
  if (c.refused !== null) return `Not compared with ${against}: ${c.refused}.`;
  const lines = [
    `Against ${against}${forced ? " (forced)" : ""}: ${c.regressions.length} regression(s), ${c.improvements.length} improvement(s).`,
    "",
  ];
  for (const [title, list] of [
    ["Regressions", c.regressions],
    ["Improvements", c.improvements],
  ] as const) {
    lines.push(`### ${title}`, "");
    if (list.length === 0) lines.push("None.");
    for (const x of list.slice(0, 60))
      lines.push(`- ${x.visit}: ${x.signal} ${x.before} -> ${x.after}`);
    lines.push("");
  }
  return lines.join("\n");
}

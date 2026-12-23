import { expectedNoise } from "./noise.ts";
import type { CrawlKnown } from "./known-findings.ts";
import type { Check, Report, VisitRecord } from "./record.ts";

/**
 * The summary of a crawl (D1 section 8.3): pure functions from visit records to what the report and
 * the readable `.md` print. Summaries only; the per-load detail stays in the raw per-visit files
 * under ~/qa-artifacts (raw data outside git).
 */

const BAD: ReadonlySet<string> = new Set(["over", "stale", "over-ceiling"]);

export type Offender = Readonly<{
  visit: string;
  persona: string;
  class: string;
  check: string;
  value: number | string | null;
  limit: number | null;
  message: string;
  blame: string | null;
  chain: readonly string[];
  slowest: string | null;
  requestId: string | null;
  traceId: string | null;
}>;

export type ClassRow = Readonly<{
  class: string;
  visits: number;
  warmMedianMs: number | null;
  warmP95Ms: number | null;
  warmMaxMs: number | null;
  coldMedianMs: number | null;
  coldMaxMs: number | null;
}>;

export type Summary = Readonly<{
  visits: number;
  ok: number;
  over: number;
  known: number;
  stale: number;
  neverReady: number;
  offenders: readonly Offender[];
  knownFindings: readonly Offender[];
  byClass: readonly ClassRow[];
  noisy: readonly string[];
  fanout: readonly string[];
}>;

const keyOf = (v: VisitRecord) => `${v.persona} ${v.id}`;

const nth = (sorted: readonly number[], q: number): number | null =>
  sorted.length === 0
    ? null
    : (sorted[Math.min(sorted.length - 1, Math.ceil(q * sorted.length) - 1)] ?? null);

const numbers = (values: readonly (number | null | undefined)[]): number[] =>
  values.filter((v): v is number => typeof v === "number").sort((a, b) => a - b);

function offenderOf(v: VisitRecord, check: Check): Offender {
  const stats = v.measured?.stats;
  const load = stats?.slowestLoad ?? null;
  const slow = load === null ? (stats?.requests?.slowest ?? null) : load.slowest;
  return {
    visit: v.id,
    persona: v.persona,
    class: v.class,
    check: check.check,
    value: check.value,
    limit: check.limit,
    message:
      check.check === "cls" && (stats?.clsSources?.length ?? 0) > 0
        ? `${check.message ?? check.check} shifted: ${(stats?.clsSources ?? []).join("; ")}`
        : (check.message ?? check.check),
    blame: stats?.blame ?? null,
    chain: load === null ? (stats?.requests?.chain ?? []) : load.chain,
    slowest:
      slow === null
        ? null
        : `${slow.endpoint} ${Math.round(slow.ms)} ms (${slow.db ?? "no db header"})`,
    requestId: slow?.requestId ?? null,
    traceId: slow?.traceId ?? null,
  };
}

export function summarise(visits: readonly VisitRecord[]): Summary {
  const checks = visits.flatMap((v) => (v.measured?.checks ?? []).map((c) => [v, c] as const));
  const offenders = checks.filter(([, c]) => BAD.has(c.status)).map(([v, c]) => offenderOf(v, c));
  const known = checks.filter(([, c]) => c.status === "known").map(([v, c]) => offenderOf(v, c));
  const offending = new Set(checks.filter(([, c]) => BAD.has(c.status)).map(([v]) => keyOf(v)));
  const classes = [...new Set(visits.map((v) => v.class))].sort();
  return {
    visits: visits.length,
    ok: visits.filter(
      (v) => !offending.has(keyOf(v)) && !checks.some(([x, c]) => x === v && c.status === "known"),
    ).length,
    over: offending.size,
    known: new Set(checks.filter(([, c]) => c.status === "known").map(([v]) => keyOf(v))).size,
    stale: checks.filter(([, c]) => c.status === "stale").length,
    neverReady: visits.filter((v) => v.outcome === "never-ready").length,
    offenders,
    knownFindings: known,
    byClass: classes.map((cls): ClassRow => {
      const mine = visits.filter((v) => v.class === cls);
      const warm = numbers(mine.map((v) => v.measured?.stats.warm.max));
      const cold = numbers(mine.map((v) => v.measured?.stats.cold.max));
      return {
        class: cls,
        visits: mine.length,
        warmMedianMs: nth(warm, 0.5),
        warmP95Ms: nth(warm, 0.95),
        warmMaxMs: nth(warm, 1),
        coldMedianMs: nth(cold, 0.5),
        coldMaxMs: nth(cold, 1),
      };
    }),
    noisy: visits.filter((v) => v.measured?.stats.noisy).map(keyOf),
    fanout: [...new Set(checks.filter(([, c]) => c.check === "fanout").map(([v]) => keyOf(v)))],
  };
}

/** A visit as committed: a pruned `VisitRecord`, where an absent key means null, 0, false, "nominal" or empty. */
export type CommittedVisit = Readonly<Record<string, unknown>>;

/**
 * The committed form of a visit (the whole report stays near 100 KB). A visit with
 * something to report (a non-ok check) keeps its statistics and request summary; a clean one keeps
 * the numbers the comparison and the class tables read. The per-load detail, chain, decoded bytes,
 * the path and the gate evidence are raw data and stay in ~/qa-artifacts.
 */
export function compactVisit(v: VisitRecord): CommittedVisit {
  const m = v.measured;
  if (m === undefined) return prune({ ...v });
  const { path: _p, wallMs: _w, gate: _g, readyRoute: _r, ...rest } = v;
  const st = m.stats;
  const r = st.requests;
  const requests =
    r === null
      ? null
      : {
          count: r.count,
          wireBytes: r.wireBytes,
          serialDepth: r.serialDepth,
          joins: r.joins,
          repeated: r.repeated,
          distinctSpacecraft: r.distinctSpacecraft,
          serverChainMs: r.serverChainMs,
          ...(m.checks.length > 0 ? { chain: r.chain, slowest: r.slowest } : {}),
        };
  const stats = {
    n: st.n,
    cold: {
      max: st.cold.max,
      restMs: st.cold.restMs,
      bootMs: st.cold.bootMs,
      state: st.cold.state,
    },
    warm: {
      readyMs: st.warm.readyMs,
      max: st.warm.max,
      median: st.warm.median,
      spreadPct: st.warm.spreadPct,
      state: st.warm.state,
    },
    longTaskMax: st.longTaskMax,
    tbt: st.tbt,
    cls: st.cls,
    warmCls: st.warmCls,
    clsSources: st.clsSources,
    blame: st.blame,
    noisy: st.noisy,
    requests,
  };
  const checks = m.checks.map(({ message: _m, ...check }) => check);
  return prune({
    ...rest,
    measured: {
      stats,
      inp: m.inp === null ? null : { ms: m.inp.ms },
      errors: m.errors,
      rendering: m.rendering,
      loadingText: m.loadingText,
      checks,
      ...(m.capped ? { capped: true } : {}),
    },
  });
}

/**
 * Drops what says nothing: null, false, 0, "nominal", empty lists and objects. In the committed
 * report an absent key means that; the readers (compare, confirm) default it. Keeps the report
 * small enough to read in a diff.
 */
export function prune<T>(value: T): T {
  return pruneAny(value) as T;
}

function pruneAny(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(pruneAny);
  if (typeof value !== "object" || value === null) return value;
  const out: Record<string, unknown> = {};
  for (const [key, inner] of Object.entries(value)) {
    const pruned = pruneAny(inner);
    const empty =
      pruned === null ||
      pruned === false ||
      pruned === 0 ||
      pruned === "nominal" ||
      (Array.isArray(pruned) && pruned.length === 0) ||
      (typeof pruned === "object" && Object.keys(pruned).length === 0);
    if (!empty) out[key] = pruned;
  }
  return out;
}

/** Every distinct message with how many visits had it: the same cause across visits is one row (UI rule 7). */
export function groupMessages(
  visits: readonly VisitRecord[],
  pick: (v: VisitRecord) => readonly string[],
): { message: string; visits: number; example: string }[] {
  const groups = new Map<string, string[]>();
  for (const v of visits)
    for (const raw of pick(v)) {
      // Ids and counts vary per visit; the cause does not.
      const message = raw
        .replace(/[0-9a-f]{8}-[0-9a-f-]{27}/g, ":id")
        .replace(/https?:\/\/[^/\s]+/g, "");
      groups.set(message, [...(groups.get(message) ?? []), keyOf(v)]);
    }
  return [...groups]
    .map(([message, list]) => ({ message, visits: list.length, example: list[0] ?? "" }))
    .sort((a, b) => b.visits - a.visits);
}

const ms = (n: number | null | undefined): string =>
  n === null || n === undefined ? "-" : `${Math.round(n)}`;
const row = (cells: readonly (string | number)[]): string => `| ${cells.join(" | ")} |`;

export function renderMarkdown(
  report: Report,
  known: readonly CrawlKnown[],
  comparison: string,
): string {
  const visits = report.visits;
  const s = summarise(visits);
  const c = report.conditions;
  const out: string[] = [];
  const env = report.environment as
    | {
        quiet?: { quiet?: boolean; load1?: number; cpus?: number; busy?: string[] };
        load1Start?: number;
        load1End?: number;
      }
    | undefined;
  out.push(`# Crawl ${report.id}`, "");
  out.push(
    `- Condition: **${c?.condition ?? "?"}** (${String(c?.serverSpacecraft ?? "?")} spacecraft on the server; client scaled to ${String(c?.clientScaledTo ?? "nothing")}; scaled endpoints: ${c?.scaledEndpoints.join(", ") || "none"}), history ${c?.history ?? "?"}, viewport ${c?.viewport ?? "?"}, Faro ${c?.faro ?? "?"}, graded ${String(c?.graded ?? "?")}`,
    `- Mode: ${report.mode ?? "?"}, ${report.workers} worker(s), cold loads ${c?.coldLoads ?? "?"}${c?.coldClasses ? ` (classes ${c.coldClasses.join(",")}, 1 elsewhere)` : ""}, warm hops ${c?.warmLoads ?? "3 (operator 1, escalating to 3)"}`,
    `- Commit ${report.commit}, wall ${report.wallS} s (visit phase), console ${c?.console ?? "?"}`,
    `- Machine: load ${String(env?.quiet?.load1 ?? "?")} at start on ${String(env?.quiet?.cpus ?? "?")} cpus, quiet: **${String(env?.quiet?.quiet ?? "?")}**${env?.quiet?.busy?.length ? ` (busy: ${env.quiet.busy.join(" | ")})` : ""}`,
    `- Visits ${s.visits}: ${s.over} offending, ${s.known} known, ${s.stale} stale entries, ${s.neverReady} never ready; skipped persona-route pairs ${report.counts.skipped}, unfillable parameters ${report.counts.unfillable}`,
    "",
  );
  out.push("## Offenders", "");
  if (s.offenders.length === 0) out.push("None.", "");
  else {
    out.push(
      row([
        "visit",
        "persona",
        "class",
        "check",
        "value",
        "limit",
        "blame",
        "slowest request",
        "request id",
        "trace id",
      ]),
    );
    out.push(row(Array(10).fill("---")));
    for (const o of s.offenders)
      out.push(
        row([
          o.visit,
          o.persona,
          o.class,
          o.check,
          String(o.value ?? "-").slice(0, 80),
          o.limit ?? "-",
          o.blame ?? "-",
          o.slowest ?? "-",
          o.requestId ?? "-",
          o.traceId ?? "-",
        ]),
      );
    out.push("", "Chains (serial request depth of each offender):", "");
    for (const o of s.offenders.filter((x) => x.chain.length > 1))
      out.push(`- ${o.persona} ${o.visit} (${o.check}): ${o.chain.join(" -> ")}`);
    out.push("");
  }
  out.push("## Known findings", "");
  if (known.length === 0 && s.knownFindings.length === 0)
    out.push("No entries in `e2e/crawl/known-findings.ts`.", "");
  else {
    out.push(
      `Entries: ${known.map((k) => `${k.finding} (${k.persona} ${k.visit} ${k.check})`).join("; ") || "none"}.`,
      "",
    );
    for (const o of s.knownFindings)
      out.push(`- ${o.persona} ${o.visit} ${o.check}: ${String(o.value ?? "").slice(0, 100)}`);
    out.push("");
  }
  out.push("## Per class (warm = max of the warm hops per visit)", "");
  out.push(
    row(["class", "visits", "warm median", "warm p95", "warm max", "cold median", "cold max"]),
    row(Array(7).fill("---")),
  );
  for (const r of s.byClass)
    out.push(
      row([
        r.class,
        r.visits,
        ms(r.warmMedianMs),
        ms(r.warmP95Ms),
        ms(r.warmMaxMs),
        ms(r.coldMedianMs),
        ms(r.coldMaxMs),
      ]),
    );
  out.push("", "## Slowest 15 visits (warm max, else cold)", "");
  out.push(
    row([
      "persona",
      "visit",
      "class",
      "warm max",
      "cold",
      "rest",
      "boot",
      "requests",
      "serial",
      "long task",
      "tbt",
      "blame",
    ]),
    row(Array(12).fill("---")),
  );
  const slowest = [...visits]
    .filter((v) => v.measured !== undefined)
    .sort(
      (a, b) =>
        (b.measured?.stats.warm.max ?? b.measured?.stats.cold.max ?? 0) -
        (a.measured?.stats.warm.max ?? a.measured?.stats.cold.max ?? 0),
    )
    .slice(0, 15);
  for (const v of slowest) {
    const st = v.measured?.stats;
    out.push(
      row([
        v.persona,
        v.id,
        v.class,
        ms(st?.warm.max),
        ms(st?.cold.max),
        ms(st?.warm.restMs[0] ?? st?.cold.restMs),
        ms(st?.cold.bootMs),
        st?.requests?.count ?? "-",
        st?.requests?.serialDepth ?? "-",
        ms(st?.longTaskMax),
        ms(st?.tbt),
        st?.blame ?? "-",
      ]),
    );
  }
  out.push("", "## Fan-out and serial chains", "");
  const chained = visits.filter(
    (v) =>
      (v.measured?.stats.requests?.serialDepth ?? 0) >= 5 ||
      (v.measured?.stats.requests?.repeated.length ?? 0) > 0 ||
      (v.measured?.stats.requests?.distinctSpacecraft ?? 0) >= 5,
  );
  if (chained.length === 0) out.push("None.");
  for (const v of chained) {
    const r = v.measured?.stats.requests;
    out.push(
      `- ${v.persona} ${v.id}: ${String(r?.count)} requests, serial depth ${String(r?.serialDepth)}${r?.repeated.length ? `, repeated ${r.repeated.map((x) => `${x.endpoint} x${String(x.count)}`).join(", ")}` : ""}${(r?.distinctSpacecraft ?? 0) >= 5 ? `, ${String(r?.distinctSpacecraft)} distinct spacecraft in URLs` : ""}`,
    );
  }
  for (const [title, pick] of [
    [
      "Errors by cause",
      (v: VisitRecord) =>
        [
          ...(v.measured?.errors.console ?? []),
          ...(v.measured?.errors.page ?? []),
          ...(v.measured?.errors.failedRequests ?? []),
        ].filter((m) => !expectedNoise(v.outcome === "gated", v.persona, m)),
    ],
    ["Rendering findings by cause", (v: VisitRecord) => v.measured?.rendering ?? []],
    ["Loading text left at ready", (v: VisitRecord) => v.measured?.loadingText ?? []],
  ] as const) {
    out.push("", `## ${title}`, "");
    const groups = groupMessages(visits, pick);
    if (groups.length === 0) out.push("None.");
    for (const g of groups.slice(0, 30))
      out.push(`- x${g.visits} ${g.message.slice(0, 200)} (first: ${g.example})`);
  }
  out.push("", "## Gating matrix", "");
  const mismatches = visits.filter(
    (v) => v.outcome === "unexpected-gate" || v.outcome === "missing-gate",
  );
  const gated = visits.filter((v) => v.outcome === "gated").map((v) => `${v.persona} ${v.route}`);
  out.push(
    `Gated as predicted: ${gated.join("; ") || "none"}. Mismatches against the expectation table: ${mismatches.map(keyOf).join("; ") || "none"}. Every other visit reached its screen (${visits.filter((v) => v.outcome === "ready").length} ready).`,
    "",
  );
  out.push(
    "## Noisy visits (warm spread over 25% of the median and 50 ms)",
    "",
    s.noisy.join("; ") || "None.",
    "",
  );
  out.push("## Comparison", "", comparison || "No previous report to compare with.", "");
  return out.join("\n");
}

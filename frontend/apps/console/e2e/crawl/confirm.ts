// The 20-load confirmation (D1 section 6.2): `run.sh --confirm <report.json>` re-runs only the
// offenders of a crawl with 20 warm (and, for a cold offender, 20 cold) loads and says which are
// confirmed: the target is a p95, so an offender is confirmed when the p95 of its 20 loads is over
// the limit. A max-of-3 offender whose p95 fits is `not-confirmed` (laptop noise), not a finding.
//   node e2e/crawl/confirm.ts list <report.json>     prints the offender pairs for CRAWL_PAIRS
//   node e2e/crawl/confirm.ts result <report.json>   reads the confirmation's visit files
import { mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import type { Report, VisitRecord } from "./record.ts";

const BAD = ["over", "stale", "over-ceiling"];
const LOADS = 20;

export type Confirmation = Readonly<{
  visit: string;
  persona: string;
  check: string;
  limit: number | null;
  n: number;
  median: number | null;
  p95: number | null;
  max: number | null;
  spreadPct: number | null;
  verdict: "confirmed" | "not-confirmed";
}>;

const rank = (sorted: readonly number[], q: number): number | null =>
  sorted.length === 0
    ? null
    : (sorted[Math.min(sorted.length - 1, Math.ceil(q * sorted.length) - 1)] ?? null);

/** The offending checks of a report: `persona:visit` pairs with the check names that failed. */
export function offendersOf(
  report: Report,
): { persona: string; visit: string; checks: string[] }[] {
  return report.visits
    .map((v) => ({
      persona: v.persona,
      visit: v.id,
      checks: (v.measured?.checks ?? []).filter((c) => BAD.includes(c.status)).map((c) => c.check),
    }))
    .filter((o) => o.checks.length > 0);
}

/** Judges one offender from its confirmation visit: p95 against the limit for timings, "still failing" otherwise. */
export function confirmOne(
  confirmation: VisitRecord,
  check: string,
  limit: number | null,
): Confirmation {
  const loads = confirmation.measured?.loads ?? [];
  const values = (
    check === "coldReady"
      ? loads.filter((l) => l.kind === "cold").map((l) => l.readyMs)
      : check === "warmReady"
        ? loads.filter((l) => l.kind === "warm").map((l) => l.readyMs)
        : check === "cls"
          ? loads.filter((l) => l.kind === "cold").map((l) => l.cls)
          : check === "longTask"
            ? loads.map((l) => l.longTaskMax)
            : check === "boot"
              ? loads.flatMap((l) => (l.kind === "cold" && l.bootMs !== null ? [l.bootMs] : []))
              : check === "tbt"
                ? loads.map((l) => l.tbt)
                : []
  ).sort((a, b) => a - b);
  const stillFailing = (confirmation.measured?.checks ?? []).some(
    (c) => c.check === check && BAD.includes(c.status),
  );
  const p95 = rank(values, 0.95);
  const median = rank(values, 0.5);
  const max = values.length === 0 ? null : (values[values.length - 1] ?? 0);
  const timed = values.length > 0 && limit !== null;
  return {
    visit: confirmation.id,
    persona: confirmation.persona,
    check,
    limit,
    n: values.length,
    median:
      median === null
        ? null
        : check === "cls"
          ? Math.round(median * 1000) / 1000
          : Math.round(median),
    p95: p95 === null ? null : check === "cls" ? Math.round(p95 * 1000) / 1000 : Math.round(p95),
    max: max === null ? null : check === "cls" ? Math.round(max * 1000) / 1000 : Math.round(max),
    spreadPct:
      values.length < 2 || !median
        ? null
        : Math.round((((values[values.length - 1] ?? 0) - (values[0] ?? 0)) / median) * 100),
    // A layout shift is a race (QA-2002): one load over the limit in the batch is enough.
    verdict: (timed ? ((check === "cls" ? max : p95) ?? 0) > (limit ?? 0) : stillFailing)
      ? "confirmed"
      : "not-confirmed",
  };
}

if (process.argv[1] !== undefined && process.argv[1].endsWith("confirm.ts")) {
  const [mode, reportPath] = process.argv.slice(2);
  if (reportPath === undefined) throw new Error("usage: confirm.ts list|result <report.json>");
  const report = JSON.parse(readFileSync(reportPath, "utf8")) as Report;
  const offenders = offendersOf(report);
  if (mode === "list") {
    console.log(offenders.map((o) => `${o.persona}:${o.visit}`).join(","));
  } else {
    const here = dirname(fileURLToPath(import.meta.url));
    const dir = join(resolve(here, "../.."), "test-results/crawl/visits");
    const repo = resolve(here, "../../../../..");
    const results: Confirmation[] = [];
    for (const o of offenders) {
      const base = `${o.persona}--${o.visit.replace(/[^\w.-]+/g, "_")}`;
      // The 20 loads come in two batches of 10 (one test each): their loads are one sample.
      const files = readdirSync(dir).filter((f) => f.startsWith(`${base}--b`));
      if (files.length === 0) continue;
      const records = files.map(
        (f) => JSON.parse(readFileSync(join(dir, f), "utf8")) as VisitRecord,
      );
      const first = records[0] as VisitRecord;
      const record: VisitRecord = {
        ...first,
        ...(first.measured
          ? {
              measured: {
                ...first.measured,
                loads: records.flatMap((r) => r.measured?.loads ?? []),
                checks: records.flatMap((r) => r.measured?.checks ?? []),
              },
            }
          : {}),
      };
      for (const check of o.checks) {
        const limit =
          report.visits
            .find((v) => v.id === o.visit && v.persona === o.persona)
            ?.measured?.checks.find((c) => c.check === check)?.limit ?? null;
        results.push(confirmOne(record, check, limit));
      }
    }
    const out = resolve(repo, process.env["CRAWL_OUT"] ?? "var/qa/crawl");
    mkdirSync(out, { recursive: true });
    const stamp = new Date()
      .toISOString()
      .replace(/[-:]/g, "")
      .replace(/\.\d+Z$/, "Z");
    const from = (reportPath.split("/").pop() ?? "")
      .replace(/^crawl-\d+T\d+Z-/, "")
      .replace(/\.json$/, "");
    const file = join(out, `confirm-${stamp}-${from}.json`);
    writeFileSync(
      file,
      `${JSON.stringify({ schema: 1, of: reportPath.split("/").pop(), loads: LOADS, results }, null, 2)}\n`,
    );
    console.log(`[confirm] ${file}`);
    for (const r of results)
      console.log(
        `[confirm] ${String(r.verdict)} ${String(r.persona)} ${String(r.visit)} ${String(r.check)}: n=${String(r.n)} median ${String(r.median)} p95 ${String(r.p95)} max ${String(r.max)} spread ${String(r.spreadPct)}% (limit ${String(r.limit)})`,
      );
  }
}

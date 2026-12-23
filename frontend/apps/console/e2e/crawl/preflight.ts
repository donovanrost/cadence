// Preflight (D1 section 11.3), run by run.sh before any timing. Node type stripping: erasable TS only.
// Prints what it found, writes e2e/.crawl/preflight.json for the report, exits 1 on a failed check.
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { isProductionDocument, snapshot } from "./conditions.ts";

const here = dirname(fileURLToPath(import.meta.url));
const out = resolve(here, "../.crawl/preflight.json");
const base = process.env["BASE_URL"] ?? `http://127.0.0.1:${process.env["PORT"] ?? "4001"}`;
const timing = process.env["CRAWL_MODE"] === "timing";
const problems: string[] = [];

const response = await fetch(`${base}/console/sign-in`).catch((e: unknown) => {
  problems.push(`the stack does not answer ${base}/console/sign-in: ${String(e)}`);
  return null;
});
const production = response !== null && isProductionDocument(await response.text());
if (response !== null && !production)
  problems.push(
    "the console is not the production build (measurement mode serves it; see dev/stack up --measure)",
  );
if (process.env["CRAWL_FARO"] === "on" && timing)
  problems.push("CRAWL_FARO=on is a separate, labelled run: set CRAWL_MODE=sweep");

const machine = snapshot([
  "e2e/crawl",
  "playwright test --project=crawl",
  "vp test --run e2e/support/crawl-routes",
]);
if (timing && !machine.quiet.quiet && process.env["CRAWL_ALLOW_BUSY"] !== "1")
  problems.push(
    `the machine is not quiet: load ${machine.quiet.load1} on ${machine.quiet.cpus} cpus (limit ${0.25 * machine.quiet.cpus}); busy: ${machine.quiet.busy.join(" | ") || "none"}. CRAWL_ALLOW_BUSY=1 overrides and the report says so`,
  );

mkdirSync(dirname(out), { recursive: true });
writeFileSync(
  out,
  `${JSON.stringify({ base, production, timing, ...machine, problems }, null, 2)}\n`,
);
console.log(
  `[preflight] production build: ${String(production)}; load ${String(machine.quiet.load1)}/${String(machine.quiet.cpus)} cpus; quiet: ${String(machine.quiet.quiet)}`,
);
if (machine.quiet.busy.length > 0)
  console.log(`[preflight] busy: ${machine.quiet.busy.join(" | ")}`);
for (const problem of problems) console.error(`[preflight] FAIL ${problem}`);
process.exit(problems.length === 0 ? 0 : 1);

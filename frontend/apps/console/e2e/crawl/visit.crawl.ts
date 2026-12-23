import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "../support/fixtures.ts";
import { crawlEnv, loadPlan, viewportOf } from "./config.ts";
import { isAged } from "./conditions.ts";
import { INVENTORY_FILE, STACK_MARKER, VISITS_DIR } from "./paths.ts";
import type { Visit } from "./inventory.ts";
import { CRAWL_KNOWN, forViewport } from "./known-findings.ts";
import { limitsFor, loadTargets, type Condition } from "./targets.ts";
import { measureVisit, recordOf, type VisitConfig } from "./visit.ts";

// The crawl (D1, D2a, D2b): one test per visit of e2e/.crawl/inventory.json. A visit is a cold load,
// warm hops, the rendering sweep and scripted interactions in a fresh context with the persona's
// saved session; its record (statistics, request summary, long tasks, checks) is judged against
// docs/qa/targets.json by class and written to test-results/crawl/visits for merge.ts. Nothing is
// intercepted and nothing is written: a request other than GET is recorded as `wrote`.

type Inventory = {
  visits: Visit[];
  fleet?: { ids: string[]; scids: string[] };
  condition?: Condition;
};

/** After this many never-ready visits the crawl stops: a broken stack must not cost 193 x 15 s. */
const NEVER_READY_STOP = 10;
const STOP_FILE = join(VISITS_DIR, "..", "never-ready.log");

function loadInventory(): Inventory {
  if (!existsSync(INVENTORY_FILE))
    throw new Error(
      `${INVENTORY_FILE} is missing: run the crawl through e2e/crawl/run.sh (pnpm test:crawl)`,
    );
  return JSON.parse(readFileSync(INVENTORY_FILE, "utf8")) as Inventory;
}

const inventory = loadInventory();
const env = crawlEnv(process.env);
const loaded = loadTargets();
const aged = isAged(
  existsSync(STACK_MARKER)
    ? (JSON.parse(readFileSync(STACK_MARKER, "utf8")) as Record<string, unknown>)
    : null,
);
const condition: Condition = env.condition ?? inventory.condition ?? "reference";
const fleet = {
  ids: new Set(inventory.fleet?.ids ?? []),
  scids: new Set(inventory.fleet?.scids ?? []),
};

function selected(all: readonly Visit[]): Visit[] {
  const only = (process.env["CRAWL_ONLY"] ?? "").split(",").filter(Boolean);
  const personas = (process.env["CRAWL_PERSONAS"] ?? "").split(",").filter(Boolean);
  // `persona:id` pairs: the confirmation of a report's offenders (confirm.ts list).
  const pairs = (process.env["CRAWL_PAIRS"] ?? "").split(",").filter(Boolean);
  if (pairs.length > 0) return all.filter((v) => pairs.includes(`${v.persona}:${v.id}`));
  return all.filter(
    (v) =>
      (only.length === 0 || only.some((o) => v.id === o || v.route === o || v.id.startsWith(o))) &&
      (personas.length === 0 || personas.includes(v.persona)),
  );
}

const neverReadySoFar = (): number =>
  existsSync(STOP_FILE) ? readFileSync(STOP_FILE, "utf8").split("\n").filter(Boolean).length : 0;

/** A confirmation takes its 20 loads in batches of 10, one test each, so none nears the test's hard limit. */
const BATCH = 10;
const batches = env.confirm ? 2 : 1;

const fileOf = (visit: Visit, batch: number): string =>
  join(
    VISITS_DIR,
    `${visit.persona}--${visit.id.replace(/[^\w.-]+/g, "_")}${env.confirm ? `--b${batch}` : ""}.json`,
  );

for (const visit of selected(inventory.visits)) {
  for (let batch = 0; batch < batches; batch += 1) {
    const plan = loadPlan(env, visit);
    const config: VisitConfig = {
      ...(env.confirm ? { ...plan, warmLoads: BATCH, coldLoads: BATCH } : plan),
      viewport: viewportOf(env),
      faro: env.faro,
      graded: true,
      limits: limitsFor(loaded.targets, visit.class, condition),
      fleet,
      known: forViewport(CRAWL_KNOWN, env.viewport, aged),
    };
    const title = `${visit.persona} ${visit.id}${env.confirm ? ` #${batch + 1}` : ""}`;
    test(title, { tag: env.confirm ? ["@confirm"] : [] }, async ({ browser }, testInfo) => {
      test.skip(
        neverReadySoFar() >= NEVER_READY_STOP,
        `crawl stopped after ${NEVER_READY_STOP} never-ready visits`,
      );
      const measured = await measureVisit(browser, visit, config);
      const { record, failure } = recordOf(visit, measured, config);
      mkdirSync(VISITS_DIR, { recursive: true });
      writeFileSync(fileOf(visit, batch), `${JSON.stringify(record)}\n`);
      if (record.outcome === "never-ready") appendFileSync(STOP_FILE, `${title}\n`);
      testInfo.annotations.push({
        type: "outcome",
        description: `${record.outcome} ${record.state ?? ""} cold ${record.measured?.stats.cold.max ?? ""} warm ${record.measured?.stats.warm.max ?? ""}`,
      });
      // A visit with an offender or a stale known entry is red with the judge's text.
      expect(failure, title).toBeNull();
    });
  }
}

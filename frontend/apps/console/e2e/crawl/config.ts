import type { ScreenClass } from "./classes.ts";
import type { Visit } from "./inventory.ts";
import type { Condition } from "./targets.ts";

/**
 * The crawl's environment (D1 section 11.2), read once and pure so it is unit-tested. Every
 * variable is optional; the defaults are the routine sweep.
 *
 * - `CRAWL_MODE`: `sweep` (default workers, indicative) or `timing` (1 worker, the quiet-machine
 *   check, the AU2 numbers). `timing` takes 3 cold loads for the ops class (DEC-D1-1 item 2).
 * - `CRAWL_WARM_LOADS` (default 3, the operator persona 1 escalating to 3) and `CRAWL_COLD_LOADS`
 *   (default 1; 3 in timing mode), `CRAWL_COLD_CLASSES` (comma list of classes the cold count
 *   applies to; default all, `ops` in timing mode). An explicit warm count applies to every persona.
 * - `CRAWL_VIEWPORT`: `desktop` (1512x1000) or `phone` (390x844).
 * - `CRAWL_FARO`: `on` is a separate, labelled run.
 * - `CRAWL_CONDITION`: `reference` or `stress`; default from the stack's spacecraft count.
 */
export type CrawlEnv = Readonly<{
  mode: "sweep" | "timing";
  warmLoads: number | null;
  coldLoads: number;
  coldClasses: readonly ScreenClass[] | null;
  viewport: "desktop" | "phone";
  faro: "off" | "on";
  condition: Condition | null;
  /** A confirmation run (`run.sh --confirm`): offenders only, 20 loads. */
  confirm: boolean;
}>;

type Source = Readonly<Record<string, string | undefined>>;

const VIEWPORTS = {
  desktop: { width: 1512, height: 1000 },
  phone: { width: 390, height: 844 },
} as const;

const count = (value: string | undefined, name: string): number | null => {
  if (value === undefined || value === "") return null;
  const n = Number(value);
  if (!Number.isInteger(n) || n < 1)
    throw new Error(`${name} must be a positive integer, got ${value}`);
  return n;
};

export function crawlEnv(env: Source): CrawlEnv {
  const mode = env["CRAWL_MODE"] === "timing" ? "timing" : "sweep";
  const classes = (env["CRAWL_COLD_CLASSES"] ?? (mode === "timing" ? "ops" : ""))
    .split(",")
    .filter(Boolean);
  const condition = env["CRAWL_CONDITION"];
  if (
    condition !== undefined &&
    condition !== "" &&
    condition !== "reference" &&
    condition !== "stress"
  )
    throw new Error(`CRAWL_CONDITION must be reference or stress, got ${condition}`);
  return {
    mode,
    warmLoads: count(env["CRAWL_WARM_LOADS"], "CRAWL_WARM_LOADS"),
    coldLoads: count(env["CRAWL_COLD_LOADS"], "CRAWL_COLD_LOADS") ?? (mode === "timing" ? 3 : 1),
    coldClasses: classes.length === 0 ? null : (classes as ScreenClass[]),
    viewport: env["CRAWL_VIEWPORT"] === "phone" ? "phone" : "desktop",
    faro: env["CRAWL_FARO"] === "on" ? "on" : "off",
    condition: condition === "reference" || condition === "stress" ? condition : null,
    confirm: env["CRAWL_CONFIRM"] === "1",
  };
}

export const viewportOf = (env: CrawlEnv) => VIEWPORTS[env.viewport];

/** How many warm and cold loads a visit takes, and whether the operator rule applies. */
export function loadPlan(env: CrawlEnv, visit: Pick<Visit, "persona" | "class" | "kind">) {
  const explicit = env.warmLoads;
  const coldApplies = env.coldClasses === null || env.coldClasses.includes(visit.class);
  return {
    coldLoads: coldApplies ? env.coldLoads : 1,
    warmLoads: explicit ?? 3,
    escalate: explicit === null && visit.persona === "operator",
    interact: visit.persona === "orgAdmin",
  };
}

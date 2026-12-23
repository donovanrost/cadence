import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import type { ScreenClass } from "./classes.ts";

/**
 * `docs/qa/targets.json` is the single source of every number the crawl judges (DEC-P1-1): nothing in
 * `e2e/crawl/` carries a P1 target. A missing or malformed file is a loud failure, not a default.
 */

export type Condition = "reference" | "stress";

type ByClass = Readonly<Record<ScreenClass, number>>;
type Json = Record<string, unknown>;

export type Targets = Readonly<{
  version: number;
  reference?: Readonly<{ stress_spacecraft?: number }>;
  screen: Readonly<{
    never_ready_ms: number;
    warm_ready_p95_ms: Readonly<Record<Condition, ByClass>>;
    cold_ready_p95_ms: ByClass;
    boot_ms: number;
    long_task_max_ms: number;
    total_blocking_time_ms: ByClass;
    inp_ms: number;
    cls: number;
    browser_allowance_ms: number;
  }>;
  test_performance?: Readonly<Record<string, unknown>>;
}>;

export type Limits = Readonly<{
  warmReady: number;
  coldReady: number;
  boot: number;
  longTask: number;
  tbt: number;
  inp: number;
  cls: number;
  neverReady: number;
  /** The server's share of a warm screen: its warm target less the browser's allowance. */
  serverAllowance: number;
  browserAllowance: number;
}>;

const CLASSES: readonly ScreenClass[] = ["ops", "setup", "admin", "data"];
const isJson = (value: unknown): value is Json =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/** Every key the crawler reads must exist and be a number; the list of what is wrong, empty when fine. */
export function validateTargets(raw: unknown): string[] {
  const problems: string[] = [];
  const screen = isJson(raw) && isJson(raw["screen"]) ? raw["screen"] : null;
  if (screen === null) return ["no `screen` object"];
  const num = (path: string, value: unknown) => {
    if (typeof value !== "number" || !Number.isFinite(value))
      problems.push(`${path} is not a number`);
  };
  const byClass = (path: string, value: unknown) => {
    for (const c of CLASSES) num(`${path}.${c}`, isJson(value) ? value[c] : undefined);
  };
  for (const key of [
    "never_ready_ms",
    "boot_ms",
    "long_task_max_ms",
    "inp_ms",
    "cls",
    "browser_allowance_ms",
  ])
    num(`screen.${key}`, screen[key]);
  const warm = isJson(screen["warm_ready_p95_ms"]) ? screen["warm_ready_p95_ms"] : {};
  byClass("screen.warm_ready_p95_ms.reference", warm["reference"]);
  byClass("screen.warm_ready_p95_ms.stress", warm["stress"]);
  byClass("screen.cold_ready_p95_ms", screen["cold_ready_p95_ms"]);
  byClass("screen.total_blocking_time_ms", screen["total_blocking_time_ms"]);
  return problems;
}

export type LoadedTargets = Readonly<{
  targets: Targets;
  file: string;
  version: number;
  sha256: string;
}>;

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "../../../../..");

export function loadTargets(root: string = repoRoot): LoadedTargets {
  const candidates = ["docs/qa/targets.json"].map((rel) => join(root, rel));
  const file = candidates.find((candidate) => existsSync(candidate));
  if (file === undefined) throw new Error(`no targets file: looked in ${candidates.join(", ")}`);
  const text = readFileSync(file, "utf8");
  const parsed: unknown = JSON.parse(text);
  const problems = validateTargets(parsed);
  if (problems.length > 0) throw new Error(`${file} is not usable: ${problems.join("; ")}`);
  const targets = parsed as Targets;
  return {
    targets,
    file: file.slice(root.length + 1),
    version: targets.version,
    sha256: createHash("sha256").update(text).digest("hex"),
  };
}

export function limitsFor(targets: Targets, cls: ScreenClass, condition: Condition): Limits {
  const s = targets.screen;
  const warm = s.warm_ready_p95_ms[condition][cls];
  return {
    warmReady: warm,
    coldReady: s.cold_ready_p95_ms[cls],
    boot: s.boot_ms,
    longTask: s.long_task_max_ms,
    tbt: s.total_blocking_time_ms[cls],
    inp: s.inp_ms,
    cls: s.cls,
    neverReady: s.never_ready_ms,
    serverAllowance: warm - s.browser_allowance_ms,
    browserAllowance: s.browser_allowance_ms,
  };
}
